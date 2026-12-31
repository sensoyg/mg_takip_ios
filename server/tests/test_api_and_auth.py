from __future__ import annotations

import asyncio
import gzip
import json
import sys
import time
from pathlib import Path

from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.main import create_app  # noqa: E402

VIN = "LSJWH409XPN999999"


def _make_client(tmp_path: Path) -> TestClient:
    app = create_app(
        {
            "data_dir": str(tmp_path),
            "admin_email": "owner@example.com",
            "admin_password": "strong-test-password",
            "disable_background": True,
            "mg4control_active_window_min": 5,
        }
    )
    return TestClient(app)


def test_auth_device_key_isolation_and_gzip_limits(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        # Health & web dashboard static page
        assert client.get("/healthz").json()["ok"] is True
        root_html = client.get("/")
        assert root_html.status_code == 200
        assert "MG Takip" in root_html.text

        # Registration is closed
        assert client.post("/api/mobile/register", json={"email": "x@y.com", "password": "p"}).status_code == 403

        # Wrong password rejected
        assert client.post("/api/mobile/login", json={"email": "owner@example.com", "password": "bad"}).status_code == 401

        # Valid login returns session token
        login = client.post("/api/mobile/login", json={"email": "owner@example.com", "password": "strong-test-password"})
        assert login.status_code == 200
        token = login.json()["token"]
        auth = {"Authorization": f"Bearer {token}"}

        # Create VIN-bound write-only device key
        dk_res = client.post("/api/v1/device-keys", headers=auth, json={"label": "Car HU", "vin": VIN})
        assert dk_res.status_code == 200
        dev_key = dk_res.json()["key"]["key"]
        assert dev_key.startswith("mgt_dev_")
        dev_headers = {"X-Device-Key": dev_key}

        # Device key MUST NOT access user/admin endpoints or send vehicle commands
        assert client.get("/api/v1/overview", headers=dev_headers).status_code == 401
        assert client.get("/api/mobile/sync", headers=dev_headers).status_code == 401
        assert client.post("/api/mobile/action", headers=dev_headers, json={"action": "command", "payload": {"command": "unlock"}}).status_code == 401
        assert client.get("/api/v1/overview", headers={"Authorization": f"Bearer {dev_key}"}).status_code == 401

        # User session token MUST NOT impersonate X-Device-Key ingest
        assert client.get("/api/ingest/mg4control/ping", headers=auth).status_code == 401

        # Valid device key ping works
        assert client.get("/api/ingest/mg4control/ping", headers=dev_headers).status_code == 200

        # VIN mismatch rejected with 403
        bad_vin = client.post("/api/ingest/mg4control/batch", headers=dev_headers, json={"vin": "OTHERVIN123", "points": []})
        assert bad_vin.status_code == 403

        # Gzip batch ingest succeeds
        now_ms = time.time() * 1000.0
        payload = {
            "vin": VIN,
            "vehicle": {"name": "MG4 Luxury"},
            "points": [
                {"ts": now_ms - 10_000, "soc": 72.0, "rangeKm": 310, "speedKmh": 45, "powerKw": 12.5, "charging": 0},
                {"ts": now_ms, "soc": 72.0, "rangeKm": 309, "speedKmh": 0, "powerKw": 0, "charging": 0},
            ],
        }
        gz_bytes = gzip.compress(json.dumps(payload).encode("utf-8"))
        ing = client.post(
            "/api/ingest/mg4control/batch",
            headers={**dev_headers, "Content-Encoding": "gzip", "Content-Type": "application/json"},
            content=gz_bytes,
        )
        assert ing.status_code == 200
        assert ing.json()["ingestedPoints"] == 2

        # Decompressed zip bomb (> 10 MB) MUST be rejected with 413
        bomb = gzip.compress(b"a" * (11 * 1024 * 1024))
        bomb_res = client.post(
            "/api/ingest/mg4control/batch",
            headers={**dev_headers, "Content-Encoding": "gzip", "Content-Type": "application/json"},
            content=bomb,
        )
        assert bomb_res.status_code == 413

        # Overview sees live MG4Control stream
        ov = client.get("/api/v1/overview", headers=auth).json()
        assert ov["mg4controlLive"] is True
        assert ov["activeVin"] == VIN
        assert ov["totals"]["raw1hzPoints"] == 2

        # Mobile sync endpoint returns unified sample
        sync = client.get("/api/mobile/sync", headers=auth).json()
        assert sync["ok"] is True
        assert len(sync["samples"]) >= 1

        # Adaptive poller skips iSmart poll while MG4Control is live
        class FakeSaic:
            def __init__(self) -> None:
                self.commands: list[tuple[str, str]] = []
                self.polls = 0

            async def fetch_status_and_charging(self, vin: str) -> dict:
                self.polls += 1
                return {"vin": vin, "ts": time.time() * 1000.0, "source": "live", "soc": 72}

            async def execute_command(self, vin: str, command: str, extra: dict | None = None) -> str:
                self.commands.append((vin, command))
                return "Kilitleme komutu gönderildi."

        fake = FakeSaic()
        client.app.state.poller.build_client = lambda: fake  # type: ignore[method-assign]
        poll_res = asyncio.run(client.app.state.poller.poll_once(force=False))
        assert poll_res["skipped"] == 1
        assert fake.polls == 0

        # Mobile action forwards command to SAIC client
        cmd_res = client.post(
            "/api/mobile/action",
            headers=auth,
            json={"action": "command", "payload": {"vin": VIN, "command": "lock"}},
        )
        assert cmd_res.status_code == 200
        assert fake.commands == [(VIN, "lock")]

        # Settings update works
        s_put = client.put("/api/v1/settings", headers=auth, json={"acPriceTry": 3.15, "pollIdleMin": 25})
        assert s_put.status_code == 200
        assert s_put.json()["settings"]["acPriceTry"] == 3.15

        # Backup run, download, and path traversal rejection
        bk = client.post("/api/v1/backups/run", headers=auth)
        assert bk.status_code == 200
        fname = bk.json()["created"]["filename"]
        dl = client.get(f"/api/v1/backups/{fname}", headers=auth)
        assert dl.status_code == 200
        assert len(dl.content) > 50
        assert client.get("/api/v1/backups/..%2F.secret_key", headers=auth).status_code in (400, 404)
        assert client.get("/api/v1/backups/evil.sqlite.gz", headers=auth).status_code == 400

        # Revoke device key -> further pings rejected
        key_id = dk_res.json()["key"]["id"]
        assert client.delete(f"/api/v1/device-keys/{key_id}", headers=auth).status_code == 200
        assert client.get("/api/ingest/mg4control/ping", headers=dev_headers).status_code == 401

        # Logout invalidates session
        assert client.post("/api/v1/logout", headers=auth).status_code == 200
        assert client.get("/api/v1/overview", headers=auth).status_code == 401


def test_vehicle_rename_paused_poller_saved_places_and_mobile_sync(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        login = client.post("/api/mobile/login", json={"email": "owner@example.com", "password": "strong-test-password"})
        auth = {"Authorization": f"Bearer {login.json()['token']}"}
        db = client.app.state.db
        db.upsert_vehicle({"vin": VIN, "brand": "MG", "model": "MG4", "series": "EH32"})
        db.upsert_sample({"vin": VIN, "ts": time.time() * 1000.0, "source": "live", "soc": 65, "targetSoc": 80})

        # Rename vehicle via PATCH /api/v1/vehicles/{vin}
        patched = client.patch(f"/api/v1/vehicles/{VIN}", headers=auth, json={"name": "Benim MG4"})
        assert patched.status_code == 200
        assert patched.json()["vehicle"]["name"] == "Benim MG4"

        # Partial upsert (e.g., MG4Control) MUST preserve custom name
        db.upsert_vehicle({"vin": VIN})
        assert db.list_vehicles()[0]["name"] == "Benim MG4"

        # Settings persist dataPaused and sanitized savedPlaces
        s_res = client.patch(
            "/api/v1/settings",
            headers=auth,
            json={
                "dataPaused": True,
                "savedPlaces": [
                    {"id": "home", "name": "Ev", "lat": 41.0, "lon": 29.0, "radiusM": 10, "icon": "house"},
                    {"id": "bad", "name": "Invalid", "lat": 999.0, "lon": 29.0},
                ],
            },
        )
        assert s_res.status_code == 200
        st = s_res.json()["settings"]
        assert st["dataPaused"] is True
        assert len(st["savedPlaces"]) == 1
        assert st["savedPlaces"][0]["radiusM"] == 50.0  # clamped minimum

        # Poller skips when dataPaused=True and force=False
        class FakeSaic:
            def __init__(self) -> None:
                self.polls = 0
                self.last_cmd: tuple[str, str, dict | None] | None = None

            async def fetch_status_and_charging(self, vin: str) -> dict:
                self.polls += 1
                return {"vin": vin, "ts": time.time() * 1000.0, "source": "live", "soc": 66}

            async def execute_command(self, vin: str, command: str, extra: dict | None = None) -> str:
                self.last_cmd = (vin, command, extra)
                return "OK"

        fake = FakeSaic()
        client.app.state.poller.build_client = lambda: fake  # type: ignore[method-assign]
        res_paused = asyncio.run(client.app.state.poller.poll_once(force=False))
        assert res_paused["paused"] is True
        assert fake.polls == 0

        # Mobile sync includes hasMore, settings, poller, latest1hz
        sync = client.get("/api/mobile/sync?limit=1", headers=auth).json()
        assert sync["ok"] is True
        assert sync["hasMore"] is True
        assert sync["settings"]["dataPaused"] is True
        assert "paused" in sync["poller"]
        assert "nextPollAt" in sync["poller"]
        assert "latest1hz" in sync

        # Mobile action charge_current injects latest targetSoc and returns verifyDelaysSec
        cmd = client.post(
            "/api/mobile/action",
            headers=auth,
            json={"action": "command", "payload": {"vin": VIN, "command": "charge_current", "currentLimitA": 8}},
        )
        assert cmd.status_code == 200
        assert cmd.json()["verifyDelaysSec"] == [6, 15, 26]
        assert fake.last_cmd is not None
        assert fake.last_cmd[2] is not None
        assert fake.last_cmd[2]["targetSoc"] == 80

