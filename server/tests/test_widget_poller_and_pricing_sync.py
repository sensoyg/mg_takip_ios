from __future__ import annotations

import asyncio
import sys
import time
from datetime import datetime
from pathlib import Path
from typing import Any
from unittest.mock import patch
from zoneinfo import ZoneInfo

from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.config import load_config  # noqa: E402
from app.main import create_app  # noqa: E402
from app.poller import AdaptivePoller  # noqa: E402

VIN = "LSJWH409XPN998877"


def _make_client(tmp_path: Path) -> TestClient:
    app = create_app(
        {
            "data_dir": str(tmp_path),
            "admin_email": "owner@example.com",
            "admin_password": "StrongPassword123!",
            "ac_price_try": 2.60,
            "dc_price_try": 10.50,
            "poll_idle_min": 20,
            "poll_night_min": 60,
            "poll_charging_min": 5,
            "timezone": "Europe/Istanbul",
            "disable_background": True,
        }
    )
    return TestClient(app)


def _login(client: TestClient) -> tuple[str, dict[str, str]]:
    res = client.post(
        "/api/mobile/login",
        json={"email": "owner@example.com", "password": "StrongPassword123!"},
    )
    assert res.status_code == 200
    token = res.json()["token"]
    return token, {"Authorization": f"Bearer {token}"}


def _create_device_key(client: TestClient, auth: dict[str, str], vin: str | None = VIN) -> str:
    res = client.post("/api/v1/device-keys", headers=auth, json={"label": "Test HU", "vin": vin})
    assert res.status_code == 200
    return res.json()["key"]["key"]


def _seed_charge_and_trip(client: TestClient, dev_headers: dict[str, str], start_ms: float) -> None:
    pts = [
        {
            "ts": start_ms + i * 60_000.0,
            "charging": 1,
            "isDc": 0,
            "soc": 40.0 + i * 2.0,
            "powerKw": 7.0,
            "voltageV": 400.0,
            "currentA": 17.5,
        }
        for i in range(11)
    ]
    trip_start = start_ms + 30 * 60_000.0
    trip_pts = [
        {
            "ts": trip_start + i * 60_000.0,
            "charging": 0,
            "speedKmh": 50.0,
            "soc": 60.0 - i * 0.5,
            "odometerKm": 500.0 + i * 1.0,
            "consumedKwh": i * 0.2,
            "regenKwh": i * 0.05,
        }
        for i in range(6)
    ]
    res = client.post(
        "/api/ingest/mg4control/batch",
        headers=dev_headers,
        json={"vin": VIN, "points": pts + trip_pts},
    )
    assert res.status_code == 200


def test_poll_charging_min_setting_and_adaptive_poller(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)

        res = client.get("/api/v1/settings", headers=auth)
        assert res.status_code == 200
        assert res.json()["settings"]["pollChargingMin"] == 5

        # Validation bounds 2..60
        assert (
            client.put("/api/v1/settings", headers=auth, json={"pollChargingMin": 1}).status_code == 422
        )
        assert (
            client.put("/api/v1/settings", headers=auth, json={"pollChargingMin": 61}).status_code == 422
        )
        ok_put = client.put("/api/v1/settings", headers=auth, json={"pollChargingMin": 3})
        assert ok_put.status_code == 200
        assert ok_put.json()["settings"]["pollChargingMin"] == 3

        db = client.app.state.db
        cfg = client.app.state.cfg
        poller: AdaptivePoller = AdaptivePoller(db, client.app.state.box, cfg)
        db.upsert_vehicle({"vin": VIN, "name": "MG4 Test"})

        now_ms = time.time() * 1000.0
        # Fresh charging=1 in latest sample -> polls at 3 min even at 03:00 night
        db.upsert_sample(
            {
                "vin": VIN,
                "ts": now_ms - 60_000.0,
                "soc": 55.0,
                "charging": 1,
                "chargingPowerKw": 7.2,
            }
        )
        night_dt = datetime(2027, 1, 2, 3, 0, 0, tzinfo=ZoneInfo("Europe/Istanbul"))
        with patch("app.poller.datetime") as mock_dt:
            mock_dt.now.return_value = night_dt
            assert poller._is_vehicle_charging(VIN, now_ms) is True
            assert poller._interval_for_vehicle_sec(VIN, now_ms) == 3 * 60

            # Stop charging -> falls back to night interval (60 min)
            db.upsert_sample(
                {
                    "vin": VIN,
                    "ts": now_ms - 5_000.0,
                    "soc": 80.0,
                    "charging": 0,
                    "chargingPowerKw": 0.0,
                }
            )
            assert poller._is_vehicle_charging(VIN, now_ms) is False
            assert poller._interval_for_vehicle_sec(VIN, now_ms) == 60 * 60

            # Stale charging=1 older than 6 hours -> ignored (falls back to night interval)
            db.execute("DELETE FROM samples WHERE vin = ?", (VIN,))
            db.upsert_sample(
                {
                    "vin": VIN,
                    "ts": now_ms - 7.0 * 3600.0 * 1000.0,
                    "soc": 55.0,
                    "charging": 1,
                }
            )
            assert poller._is_vehicle_charging(VIN, now_ms) is False
            assert poller._interval_for_vehicle_sec(VIN, now_ms) == 60 * 60

            # Newer telemetry_1hz charging=1 overrides stale sample charging=0
            db.upsert_sample(
                {
                    "vin": VIN,
                    "ts": now_ms - 120_000.0,
                    "soc": 55.0,
                    "charging": 0,
                }
            )
            db.execute(
                "INSERT INTO telemetry_1hz (vin, ts, charging, soc, power_kw) VALUES (?, ?, 1, 56.0, 11.0)",
                (VIN, now_ms - 10_000.0),
            )
            assert poller._is_vehicle_charging(VIN, now_ms) is True
            assert poller._interval_for_vehicle_sec(VIN, now_ms) == 3 * 60


def test_widget_endpoint_auth_and_vhal_precedence(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        # Requires Bearer user auth
        assert client.get("/api/v1/widget").status_code == 401

        _, auth = _login(client)
        dev_key = _create_device_key(client, auth)
        dev_headers = {"X-Device-Key": dev_key}

        # Device key cannot access /api/v1/widget
        assert client.get("/api/v1/widget", headers={"Authorization": f"Bearer {dev_key}"}).status_code == 401

        db = client.app.state.db
        db.upsert_vehicle({"vin": VIN, "name": "Siyah MG4"})
        now_ms = time.time() * 1000.0
        db.upsert_sample(
            {
                "vin": VIN,
                "ts": now_ms - 300_000.0,
                "soc": 61.0,
                "rangeKm": 240.0,
                "targetSoc": 80.0,
                "locked": 1,
                "climateOn": 0,
                "charging": 1,
                "gunConnected": 1,
                "chargeCode": 1,
                "chargingPowerKw": 7.0,
                "chargeRemainingMin": 90.0,
            }
        )

        # Ingest newer 1 Hz frame saying charging stopped (0) and soc=65
        res_b = client.post(
            "/api/ingest/mg4control/batch",
            headers=dev_headers,
            json={
                "vin": VIN,
                "points": [
                    {
                        "ts": now_ms - 5_000.0,
                        "soc": 65.0,
                        "rangeKm": 260.0,
                        "charging": 0,
                        "powerKw": 0.0,
                        "speedKmh": 0.0,
                        "isDc": 0,
                    }
                ],
            },
        )
        assert res_b.status_code == 200

        w = client.get(f"/api/v1/widget?vin={VIN}", headers=auth)
        assert w.status_code == 200
        data = w.json()
        assert data["ok"] is True
        assert data["activeVin"] == VIN
        assert data["vehicleTitle"] == "Siyah MG4"
        assert data["soc"] == 65.0
        assert data["rangeKm"] == 260.0
        assert data["targetSoc"] == 80.0
        assert data["locked"] == 1
        assert data["charging"] == 0
        assert data["chargingPowerKw"] == 0.0
        assert data["chargeRemainingMin"] is None
        assert data["mg4controlLive"] is True
        assert data["updatedAt"] >= now_ms - 6_000.0


def test_pricing_sync_lww_protection_and_ws_pushes(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        token, auth = _login(client)
        dev_key = _create_device_key(client, auth)
        dev_headers = {"X-Device-Key": dev_key}

        # Auth isolation on pricing-sync
        assert client.post("/api/ingest/mg4control/pricing-sync", json={}).status_code == 401
        assert client.post(
            "/api/ingest/mg4control/pricing-sync",
            headers={"X-Device-Key": dev_key},
            json={"vin": "OTHERVIN000000001"},
        ).status_code == 403

        base_ms = time.time() * 1000.0 - 3600_000.0
        _seed_charge_and_trip(client, dev_headers, base_ms)
        chg_rows = client.app.state.db.query_all("SELECT * FROM charges WHERE vin = ?", (VIN,))
        assert len(chg_rows) == 1
        charge_id = str(chg_rows[0]["id"])
        charge_start_ts = float(chg_rows[0]["start_ts"])

        # 1. Unedited MG4Control defaults (updatedAt == 0) must NEVER overwrite server TRY tariffs
        r0 = client.post(
            "/api/ingest/mg4control/pricing-sync",
            headers=dev_headers,
            json={
                "vin": VIN,
                "tariffs": {"acPrice": 0.187, "dcPrice": 0.45, "updatedAt": 0},
            },
        )
        assert r0.status_code == 200
        assert r0.json()["tariffs"]["acPriceTry"] == 2.60
        assert r0.json()["tariffs"]["dcPriceTry"] == 10.50

        # 2. Connect both viewer WS & vehicle WS, push from device updates server + broadcasts pricing_updated
        t1 = time.time() * 1000.0 - 10_000.0
        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as veh_ws:
            # Consume initial status if sent
            veh_ws.receive_json()
            with client.websocket_connect(f"/api/v1/live/ws?vin={VIN}", headers=auth) as viewer_ws:
                viewer_ws.receive_json()  # initial status

                r1 = client.post(
                    "/api/ingest/mg4control/pricing-sync",
                    headers=dev_headers,
                    json={
                        "vin": VIN,
                        "tariffs": {"acPriceTry": 4.25, "dcPriceTry": 12.75, "updatedAt": t1},
                        "chargeOverrides": [
                            {
                                "startTs": charge_start_ts + 90_000.0,  # within +-2 min match window
                                "unitPriceTry": 8.50,
                                "updatedAt": t1,
                            }
                        ],
                    },
                )
                assert r1.status_code == 200
                body = r1.json()
                assert body["tariffs"]["acPriceTry"] == 4.25
                assert body["tariffs"]["dcPriceTry"] == 12.75
                assert len(body["chargeOverrides"]) == 1
                assert body["chargeOverrides"][0]["unitPriceTry"] == 8.50
                assert body["chargeOverrides"][0]["costOverride"] is True

                # Viewer receives pricing_updated
                ev = viewer_ws.receive_json()
                assert ev["type"] == "pricing_updated"
                assert ev["tariffs"]["acPriceTry"] == 4.25

                # Trip cost recalculated with new override/tariffs
                trip_row = client.app.state.db.query_one("SELECT unit_price_try FROM trips WHERE vin = ?", (VIN,))
                assert trip_row is not None
                assert abs(trip_row["unit_price_try"] - 8.50) < 0.02

                # 3. Stale device timestamp is ignored (server wins)
                r_stale = client.post(
                    "/api/ingest/mg4control/pricing-sync",
                    headers=dev_headers,
                    json={
                        "vin": VIN,
                        "tariffs": {"acPriceTry": 1.0, "dcPriceTry": 2.0, "updatedAt": t1 - 5000.0},
                        "chargeOverrides": [
                            {
                                "startTs": charge_start_ts,
                                "unitPriceTry": 1.0,
                                "updatedAt": t1 - 5000.0,
                            }
                        ],
                    },
                )
                assert r_stale.status_code == 200
                assert r_stale.json()["tariffs"]["acPriceTry"] == 4.25
                assert r_stale.json()["chargeOverrides"][0]["unitPriceTry"] == 8.50

                # 4. Server settings update pushes pricing_sync to vehicle WS
                s_res = client.put(
                    "/api/v1/settings",
                    headers=auth,
                    json={"acPriceTry": 3.80, "dcPriceTry": 11.20},
                )
                assert s_res.status_code == 200
                v_msg = veh_ws.receive_json()
                while v_msg.get("type") == "stream":
                    v_msg = veh_ws.receive_json()
                assert v_msg["type"] == "pricing_sync"
                assert v_msg["tariffs"]["acPriceTry"] == 3.80
                assert v_msg["tariffs"]["dcPriceTry"] == 11.20

                # 5. Server per-charge cost patch pushes pricing_sync to vehicle WS
                p_res = client.patch(
                    f"/api/v1/charges/{charge_id}/cost",
                    headers=auth,
                    json={"unitPriceTry": 9.90},
                )
                assert p_res.status_code == 200
                v_msg2 = veh_ws.receive_json()
                while v_msg2.get("type") == "stream":
                    v_msg2 = veh_ws.receive_json()
                assert v_msg2["type"] == "pricing_sync"
                assert v_msg2["chargeOverrides"][0]["unitPriceTry"] == 9.90

        # 6. Clear override from device with newer timestamp
        t_clear = time.time() * 1000.0 + 10_000.0
        r_clear = client.post(
            "/api/ingest/mg4control/pricing-sync",
            headers=dev_headers,
            json={
                "vin": VIN,
                "chargeOverrides": [
                    {
                        "startTs": charge_start_ts,
                        "clear": True,
                        "updatedAt": t_clear,
                    }
                ],
            },
        )
        assert r_clear.status_code == 200
        cleared = client.app.state.db.query_one("SELECT cost_override, unit_price_try FROM charges WHERE id = ?", (charge_id,))
        assert cleared["cost_override"] == 0
        assert cleared["unit_price_try"] == 3.80  # reverted to default AC tariff

        # 7. ingest_history applies price override onto existing 1 Hz charge via LWW
        t_hist = t_clear + 5_000.0
        h_res = client.post(
            "/api/ingest/mg4control/history",
            headers=dev_headers,
            json={
                "vin": VIN,
                "charges": [
                    {
                        "startTs": charge_start_ts + 100_000.0,  # within +-2 min
                        "endTs": charge_start_ts + 600_000.0,
                        "isDc": False,
                        "energyKwh": 1.2,
                        "unitPriceTry": 7.77,
                        "costUpdatedAt": t_hist,
                    }
                ],
            },
        )
        assert h_res.status_code == 200
        updated = client.app.state.db.query_one("SELECT unit_price_try, cost_override FROM charges WHERE id = ?", (charge_id,))
        assert updated["cost_override"] == 1
        assert updated["unit_price_try"] == 7.77
