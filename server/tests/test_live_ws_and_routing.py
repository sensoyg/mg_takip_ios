from __future__ import annotations

import asyncio
import json
import sys
import threading
import time
from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.live_hub import LiveHub, frame_to_latest1hz, merge_vhal_over_sample, normalize_live_frame  # noqa: E402
from app.main import create_app  # noqa: E402
from app.saic.client import SaicClient  # noqa: E402
from app.saic.crypto import sha256_hex  # noqa: E402
from app.telemetry import ingest_batch, normalize_point  # noqa: E402

VIN = "LSJWH409XPN999999"
VIN2 = "LSJWH409XPN888888"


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


def _login(client: TestClient) -> tuple[str, dict[str, str]]:
    res = client.post("/api/mobile/login", json={"email": "owner@example.com", "password": "strong-test-password"})
    assert res.status_code == 200
    token = res.json()["token"]
    return token, {"Authorization": f"Bearer {token}"}


def _create_device_key(client: TestClient, auth: dict[str, str], vin: str | None = VIN) -> tuple[str, str]:
    res = client.post("/api/v1/device-keys", headers=auth, json={"label": "Test HU", "vin": vin})
    assert res.status_code == 200
    info = res.json()["key"]
    return info["id"], info["key"]


def _expect_ws_close(client: TestClient, url: str, expected_code: int, *, headers: dict[str, str] | None = None, first_msg: dict[str, Any] | None = None) -> None:
    with pytest.raises(WebSocketDisconnect) as exc_info:
        with client.websocket_connect(url, headers=headers or {}) as ws:
            if first_msg is not None:
                ws.send_json(first_msg)
            ws.receive_json()
    assert exc_info.value.code == expected_code


def test_healthz_version_and_ws_auth_isolation(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        hz = client.get("/healthz").json()
        assert hz["ok"] is True
        assert hz["version"] == "1.2.2"

        token, auth = _login(client)
        key_id, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}

        # Vehicle WS auth failures
        _expect_ws_close(client, f"/api/ingest/mg4control/ws?vin={VIN}", 4401)
        _expect_ws_close(client, f"/api/ingest/mg4control/ws?vin={VIN}", 4401, headers={"X-Device-Key": "mgt_dev_invalid"})
        # Bearer token must NOT authenticate device WS
        _expect_ws_close(client, f"/api/ingest/mg4control/ws?vin={VIN}", 4401, headers=auth)
        # Key-bound VIN mismatch -> 4403
        _expect_ws_close(client, f"/api/ingest/mg4control/ws?vin={VIN2}", 4403, headers=dev_headers)

        # Viewer WS auth failures
        _expect_ws_close(client, "/api/v1/live/ws", 4401, headers={"Authorization": "Bearer invalid-token"})
        _expect_ws_close(client, "/api/v1/live/ws", 4401, first_msg={"type": "auth", "token": "bad-token"})
        _expect_ws_close(client, "/api/v1/live/ws", 4401, first_msg={"type": "ping"})
        # Device key must NOT authenticate viewer WS
        _expect_ws_close(client, "/api/v1/live/ws", 4401, headers={"Authorization": f"Bearer {dev_key}"})
        _expect_ws_close(client, "/api/v1/live/ws", 4401, first_msg={"type": "auth", "token": dev_key})
        # Query-string token is ignored/rejected
        _expect_ws_close(client, f"/api/v1/live/ws?token={token}", 4401, first_msg={"type": "ping"})

        # Valid vehicle WS connects and receives stream=false when 0 viewers
        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
            msg = vws.receive_json()
            assert msg == {"type": "stream", "enabled": False, "hz": 1}
            vws.send_json({"type": "hello", "vin": VIN, "version": "2.7.3.0", "allowRemoteCommands": True})
            msg2 = vws.receive_json()
            assert msg2 == {"type": "stream", "enabled": False, "hz": 1}
            vws.send_json({"type": "ping", "ts": 12345})
            pong = vws.receive_json()
            assert pong["type"] == "pong" and pong["ts"] == 12345

        # Valid viewer WS via Authorization header
        with client.websocket_connect(f"/api/v1/live/ws?vin={VIN}", headers=auth) as cws:
            st = cws.receive_json()
            assert st["type"] == "status"
            assert st["mg4controlConnected"] is False
            cws.send_json({"type": "ping", "ts": 99})
            assert cws.receive_json()["type"] == "pong"

        # Valid viewer WS via first-frame auth (browser flow)
        with client.websocket_connect("/api/v1/live/ws") as cws:
            cws.send_json({"type": "auth", "token": token, "vin": VIN})
            st = cws.receive_json()
            assert st["type"] == "status"
            assert st["vin"] == VIN

        # Revoked device key rejected with 4401
        assert client.delete(f"/api/v1/device-keys/{key_id}", headers=auth).status_code == 200
        _expect_ws_close(client, f"/api/ingest/mg4control/ws?vin={VIN}", 4401, headers=dev_headers)


def test_viewer_max_cap_1013(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        hub: LiveHub = client.app.state.live_hub
        hub.max_viewers = 2
        with client.websocket_connect("/api/v1/live/ws", headers=auth) as w1:
            assert w1.receive_json()["type"] == "status"
            with client.websocket_connect("/api/v1/live/ws", headers=auth) as w2:
                assert w2.receive_json()["type"] == "status"
                _expect_ws_close(client, "/api/v1/live/ws", 1013, headers=auth)


def test_viewer_driven_stream_toggle_and_zero_sqlite_writes(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        token, auth = _login(client)
        _, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}
        db = client.app.state.db

        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
            assert vws.receive_json() == {"type": "stream", "enabled": False, "hz": 1}

            # 0 -> 1 viewer enables stream
            with client.websocket_connect(f"/api/v1/live/ws?vin={VIN}", headers=auth) as c1:
                assert c1.receive_json()["mg4controlConnected"] is True
                assert vws.receive_json() == {"type": "stream", "enabled": True, "hz": 1}

                # 1 -> 2 viewers keeps stream enabled without toggling
                with client.websocket_connect("/api/v1/live/ws") as c2:
                    c2.send_json({"type": "auth", "token": token, "vin": None})
                    assert c2.receive_json()["type"] == "status"

                    before_1hz = db.query_one("SELECT COUNT(*) FROM telemetry_1hz")[0]
                    before_samples = db.query_one("SELECT COUNT(*) FROM samples")[0]

                    base_ts = time.time() * 1000.0
                    for i in range(5):
                        vws.send_json(
                            {
                                "type": "live_frame",
                                "vin": VIN,
                                "ts": base_ts + i * 1000.0,
                                "data": {
                                    "speedKmh": 40 + i,
                                    "soc": 70.0,
                                    "lat": 41.0 + i * 0.0001,
                                    "lon": 29.0 + i * 0.0001,
                                    "heading": 90.0 + i,
                                    "climateOn": 1,
                                    "hvacSetpointC": 21.5,
                                    "hvacFanLevel": 3,
                                    "tyreFlBar": 2.20,
                                    "tyreFrBar": 2.20,
                                    "tyreRlBar": 2.20,
                                    "tyreRrBar": 2.20,
                                    "tyreFlTempC": 30.0,
                                    "tyreFrTempC": 30.0,
                                    "tyreRlTempC": 30.0,
                                    "tyreRrTempC": 30.0,
                                },
                            }
                        )
                        f1 = c1.receive_json()
                        f2 = c2.receive_json()
                        assert f1["type"] == "live_frame"
                        assert f1["mg4controlConnected"] is True
                        assert f1["data"]["speedKmh"] == 40 + i
                        assert f2["data"]["speedKmh"] == 40 + i
                        # Speed >= 2.0 keeps tyres; test placeholder filter separately at speed=0

                    # Zero per-second SQLite writes during live streaming
                    assert db.query_one("SELECT COUNT(*) FROM telemetry_1hz")[0] == before_1hz
                    assert db.query_one("SELECT COUNT(*) FROM samples")[0] == before_samples

                    # Send stationary placeholder tyres (30 C / 2.20 bar) — must be stripped
                    vws.send_json(
                        {
                            "type": "live_frame",
                            "vin": VIN,
                            "ts": base_ts + 6000.0,
                            "data": {
                                "speedKmh": 0.0,
                                "tyreFlBar": 2.20,
                                "tyreFrBar": 2.20,
                                "tyreRlBar": None,
                                "tyreRrBar": 2.20,
                                "tyreFlTempC": 30.0,
                                "tyreFrTempC": 30.0,
                                "tyreRlTempC": 30.0,
                                "tyreRrTempC": 30.0,
                            },
                        }
                    )
                    # Note: prior frames had tyres kept at speed>=40; verify stationary placeholder did NOT update tyre sensorTs
                    c1_stat = c1.receive_json()
                    c2.receive_json()
                    assert c1_stat["data"]["sensorTs"]["tyreFlBar"] == base_ts + 4000.0

                # Closing viewer 2 keeps stream enabled (1 viewer left)
                ov = client.get(f"/api/v1/overview?vin={VIN}", headers=auth).json()
                assert ov["mg4controlConnected"] is True
                assert ov["mg4controlLive"] is True
                assert ov["liveViewers"] == 1
                assert ov["latest1hz"]["speed_kmh"] == 0.0

                sync = client.get(f"/api/mobile/sync?vin={VIN}", headers=auth).json()
                assert sync["mg4controlConnected"] is True
                assert sync["latest1hz"]["speed_kmh"] == 0.0

            # 1 -> 0 viewer disables stream
            assert vws.receive_json() == {"type": "stream", "enabled": False, "hz": 1}


def test_stale_vehicle_ws_replacement_conn_id_guard(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        _, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}
        hub: LiveHub = client.app.state.live_hub

        cm_old = client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers)
        old_ws = cm_old.__enter__()
        assert old_ws.receive_json()["type"] == "stream"
        old_conn_id = hub._vehicles[VIN].conn_id

        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as new_ws:
            assert new_ws.receive_json()["type"] == "stream"
            new_conn_id = hub._vehicles[VIN].conn_id
            assert new_conn_id != old_conn_id

            # Close old socket cleanly; must NOT unregister the live replacement
            cm_old.__exit__(None, None, None)
            assert hub.is_vehicle_connected(VIN) is True
            assert hub._vehicles[VIN].conn_id == new_conn_id

        assert hub.is_vehicle_connected(VIN) is False


def test_vhal_first_merge_placeholder_tyres_and_strict_sentinels(tmp_path: Path) -> None:
    # Placeholder tyre filter at speed=0 and sentinel filtering on live_frame
    norm = normalize_live_frame(
        {
            "ts": 1_800_000_010_000.0,
            "speedKmh": 0.0,
            "outsideTempC": 14.5,
            "insideTempC": 21.0,
            "climateOn": 15,  # invalid sentinel -> None
            "hvacAcOn": True,
            "hvacEcoOn": False,
            "locked": 255,  # invalid sentinel -> None
            "doorsOpen": 0,
            "charging": 0,
            "chargingPowerKw": 7.2,
            "chargingVoltageV": 230.0,
            "chargingCurrentA": 31.0,
            "acCurrentCode": 4,
            "tyreFlBar": 2.20,
            "tyreFrBar": 2.20,
            "tyreRlBar": None,
            "tyreRrBar": 2.20,
            "tyreFlTempC": 30.0,
            "tyreFrTempC": 30.0,
            "tyreRlTempC": 30.0,
            "tyreRrTempC": 30.0,
        }
    )
    assert norm["extTempC"] == 14.5
    assert norm["intTempC"] == 21.0
    assert "climateOn" not in norm
    assert "locked" not in norm
    assert norm["hvacAcOn"] == 1
    assert norm["hvacEcoOn"] == 0
    assert norm["doorsOpen"] == 0
    assert norm["chargeCurrentLimitLabel"] == "MAX"
    assert "chargeCurrentLimitA" not in norm
    assert "chargingPowerKw" not in norm
    assert "tyreFlBar" not in norm
    assert "tyreFlTempC" not in norm

    # Merge VHAL over iSmart sample: preserves iSmart-only fields and clears stale doorsOpenMask
    db_sample = {
        "vin": VIN,
        "ts": 1_800_000_020_000.0,
        "source": "live",
        "bootOpen": 1,
        "bonnetOpen": 0,
        "auxV": 12.6,
        "windowsOpen": 1,
        "windowsOpenMask": 2,
        "sunroofOpen": 0,
        "handbrake": 1,
        "doorsOpen": 1,
        "doorsOpenMask": 1,
        "chargeCurrentLimitA": 16,
        "climateOn": 0,
        "charging": 1,
        "chargingPowerKw": 6.8,
        "chargingVoltageV": 229.0,
        "chargingCurrentA": 29.0,
    }
    merged = merge_vhal_over_sample(
        db_sample,
        {
            "vin": VIN,
            "ts": 1_800_000_010_000.0,
            "doorsOpen": 0,
            "climateOn": 1,
            "hvacSetpointC": 22.0,
            "charging": 0,
            "acCurrentCode": 4,
            "chargeCurrentLimitLabel": "MAX",
            "bootOpen": 0,  # must never override iSmart-only field
        },
        mg4_connected=True,
    )
    assert merged is not None
    assert merged["doorsOpen"] == 0
    assert merged["doorsOpenMask"] == 0
    assert merged["climateOn"] == 1
    assert merged["hvacSetpointC"] == 22.0
    assert merged["bootOpen"] == 1
    assert merged["bonnetOpen"] == 0
    assert merged["auxV"] == 12.6
    assert merged["windowsOpen"] == 1
    assert merged["windowsOpenMask"] == 2
    assert "chargingPowerKw" not in merged
    assert "chargingVoltageV" not in merged
    assert "chargingCurrentA" not in merged
    assert "chargeCurrentLimitA" not in merged

    # doorsOpen > 0 without mask clears stale mask == 0 to None
    merged_open = merge_vhal_over_sample(
        {"vin": VIN, "ts": 1_800_000_000_000.0, "doorsOpen": 0, "doorsOpenMask": 0},
        {"vin": VIN, "ts": 1_800_000_005_000.0, "doorsOpen": 1},
        mg4_connected=True,
    )
    assert merged_open is not None
    assert merged_open["doorsOpen"] == 1
    assert merged_open["doorsOpenMask"] is None

    # frame_to_latest1hz preserves trip_id and charge_id
    proj = frame_to_latest1hz(
        {"vin": VIN, "ts": 1_800_000_010_000.0, "speedKmh": 72.5, "extTempC": 12.0, "hvacSetpointC": 23.0},
        {"vin": VIN, "ts": 1_800_000_005_000.0, "trip_id": "t_1", "charge_id": "c_2", "speed_kmh": 10.0},
    )
    assert proj is not None
    assert proj["trip_id"] == "t_1"
    assert proj["charge_id"] == "c_2"
    assert proj["speed_kmh"] == 72.5
    assert proj["outside_temp_c"] == 12.0
    assert proj["hvac_setpoint_c"] == 23.0

    # normalize_point & samples bucket store new optional VHAL fields
    pt = normalize_point(
        {
            "ts": 1_800_000_000_000.0,
            "climateOn": 1,
            "hvacFanLevel": 4,
            "hvacDefrostFront": 1,
            "hvacDefrostRear": 2,  # invalid sentinel -> None
            "seatHeatLeft": 3,
            "steeringHeat": 1,
            "batteryHeat": 0,
            "gunConnected": 1,
            "targetSoc": 80,
            "acCurrentCode": 3,
            "chargePortLocked": 1,
            "locked": 0,
            "doorsOpen": 1,
            "gear": "D",
            "inPark": 0,
            "onePedal": 1,
        }
    )
    assert pt is not None
    assert pt["climate_on"] == 1
    assert pt["hvac_defrost_rear"] is None
    assert pt["charge_current_limit_a"] == 16
    assert pt["charge_current_limit_label"] == "16A"

    with _make_client(tmp_path) as client:
        db = client.app.state.db
        cfg = client.app.state.cfg
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {
                        "ts": 1_800_000_000_000.0,
                        "ready": 0,
                        "climateOn": 1,
                        "hvacFanLevel": 5,
                        "seatHeatLeft": 2,
                        "steeringHeat": 1,
                        "gunConnected": 1,
                        "targetSoc": 90,
                        "acCurrentCode": 2,
                        "locked": 1,
                        "gear": "P",
                        "inPark": 1,
                        "onePedal": 1,
                    }
                ],
            },
        )
        s = db.latest_sample(VIN)
        assert s["climateOn"] == 1
        assert s["hvacFanLevel"] == 5
        assert s["seatHeatLeft"] == 2
        assert s["steeringHeat"] == 1
        assert s["gunConnected"] == 1
        assert s["targetSoc"] == 90.0
        assert s["chargeCurrentLimitA"] == 8
        assert s["chargeCurrentLimitLabel"] == "8A"
        assert s["locked"] == 1
        assert s["gear"] == "P"
        assert s["inPark"] == 1
        assert s["onePedal"] == 1


def test_poller_suppressed_while_ws_connected_and_resumes_on_disconnect(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        _, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}
        db = client.app.state.db
        poller = client.app.state.poller
        db.upsert_vehicle({"vin": VIN, "name": "MG4"})

        class FakeSaic:
            def __init__(self) -> None:
                self.polls = 0

            async def fetch_status_and_charging(self, vin: str) -> dict[str, Any]:
                self.polls += 1
                return {"vin": vin, "ts": time.time() * 1000.0, "source": "live", "soc": 66.0}

        fake = FakeSaic()
        monkeypatch.setattr(poller, "build_client", lambda: fake)

        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
            assert vws.receive_json()["type"] == "stream"
            # Even with zero telemetry_1hz rows, non-force poll is skipped while WS is connected
            r1 = asyncio.run(poller.poll_once(force=False))
            assert r1["skipped"] == 1 and r1["polled"] == 0
            assert fake.polls == 0

        # After disconnect, poller resumes automatically
        r2 = asyncio.run(poller.poll_once(force=False))
        assert r2["polled"] == 1
        assert fake.polls == 1


def test_smart_command_routing_ok_reject_fallbacks_and_ismart_only(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    with _make_client(tmp_path) as client:
        token, auth = _login(client)
        key_id, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}
        db = client.app.state.db
        poller = client.app.state.poller
        hub: LiveHub = client.app.state.live_hub
        db.upsert_vehicle({"vin": VIN, "name": "MG4"})
        db.upsert_sample({"vin": VIN, "ts": time.time() * 1000.0, "source": "live", "auxV": 12.7, "bootOpen": 0})

        ismart_calls: list[tuple[str, str, dict[str, Any]]] = []
        scheduled_polls: list[str] = []

        class FakeSaic:
            async def execute_command(self, vin: str, command: str, extra: dict[str, Any] | None = None) -> str:
                ismart_calls.append((vin, command, dict(extra or {})))
                return f"iSmart ok: {command}"

        monkeypatch.setattr(poller, "build_client", lambda: FakeSaic())
        monkeypatch.setattr(poller, "schedule_post_command_polls", lambda vin: scheduled_polls.append(vin))
        hub.cmd_timeout_s = 0.25

        connected_ev = threading.Event()
        stop_ev = threading.Event()
        received_cmds: list[dict[str, Any]] = []
        thread_errors: list[BaseException] = []
        mode = {"behavior": "ok"}

        def vehicle_loop() -> None:
            try:
                with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
                    assert vws.receive_json()["type"] == "stream"
                    # Seed MAX AC limit in live_hub for fallback paired-field test
                    vws.send_json(
                        {
                            "type": "live_frame",
                            "vin": VIN,
                            "ts": time.time() * 1000.0,
                            "data": {"targetSoc": 80, "acCurrentCode": 4, "chargeCurrentLimitLabel": "MAX"},
                        }
                    )
                    connected_ev.set()
                    while not stop_ev.is_set():
                        msg = vws.receive_json()
                        if msg.get("type") == "command":
                            received_cmds.append(msg)
                            beh = mode["behavior"]
                            if beh == "ok":
                                vws.send_json(
                                    {
                                        "type": "command_result",
                                        "requestId": msg["requestId"],
                                        "vin": VIN,
                                        "status": "ok",
                                        "verified": True,
                                        "message": "Klima açıldı.",
                                        "liveState": {"climateOn": 1, "hvacSetpointC": msg["params"].get("temperatureC", 22)},
                                    }
                                )
                            elif beh == "rejected":
                                vws.send_json(
                                    {
                                        "type": "command_result",
                                        "requestId": msg["requestId"],
                                        "vin": VIN,
                                        "status": "rejected",
                                        "verified": False,
                                        "reason": "vehicle_moving",
                                        "message": "Hareket halinde şarj komutu reddedildi.",
                                    }
                                )
                            elif beh == "error":
                                vws.send_json(
                                    {
                                        "type": "command_result",
                                        "requestId": msg["requestId"],
                                        "vin": VIN,
                                        "status": "error",
                                        "reason": "vhal_write_failed",
                                        "message": "VHAL hatası",
                                    }
                                )
                            elif beh == "timeout":
                                continue
                            elif beh == "disconnect":
                                vws.close()
                                return
                        elif msg.get("type") == "stop":
                            return
            except WebSocketDisconnect:
                return
            except BaseException as exc:
                thread_errors.append(exc)

        t = threading.Thread(target=vehicle_loop, daemon=True)
        t.start()
        assert connected_ev.wait(timeout=3.0)
        time.sleep(0.05)

        try:
            # 1. climate_on with legacy 'temperature' normalized to 'temperatureC' -> via mg4control, no iSmart poll
            res_ok = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "climate_on", "temperature": 23}},
            )
            assert res_ok.status_code == 200
            body = res_ok.json()
            assert body["ok"] is True
            assert body["via"] == "mg4control"
            assert body["verified"] is True
            assert "verifyDelaysSec" not in body
            assert body["liveState"]["climateOn"] == 1
            assert body["liveState"]["hvacSetpointC"] == 23
            assert body["liveState"]["auxV"] == 12.7  # iSmart-only preserved
            assert received_cmds[-1]["params"]["temperatureC"] == 23
            assert len(ismart_calls) == 0
            assert len(scheduled_polls) == 0

            # 2. climate_on with 'temperatureC' and steering_wheel_heat '0' truthiness fix
            res_sw = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "steering_wheel_heat", "seatLeft": "0", "steeringHeat": "1"}},
            )
            assert res_sw.status_code == 200
            assert res_sw.json()["via"] == "mg4control"
            assert received_cmds[-1]["params"]["steeringHeat"] == 1

            # 3. iSmart-only command bypasses WS completely
            before_cmds = len(received_cmds)
            res_lock = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "lock"}},
            )
            assert res_lock.status_code == 200
            assert res_lock.json()["via"] == "ismart"
            assert res_lock.json()["fallbackReason"] is None
            assert res_lock.json()["verifyDelaysSec"] == [6, 15, 26]
            assert len(received_cmds) == before_cmds
            assert ismart_calls[-1][1] == "lock"

            # 4. Explicit rejected -> HTTP 409, ZERO iSmart calls!
            mode["behavior"] = "rejected"
            before_ismart = len(ismart_calls)
            res_rej = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "charge_start"}},
            )
            assert res_rej.status_code == 409
            rbody = res_rej.json()
            assert rbody["ok"] is False
            assert rbody["rejected"] is True
            assert rbody["via"] == "mg4control"
            assert rbody["reason"] == "vehicle_moving"
            assert len(ismart_calls) == before_ismart

            # 5. Transient error -> falls back to iSmart (filling paired targetSoc=80 from live_hub!)
            mode["behavior"] = "error"
            res_err = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "charge_current", "currentLimitA": 8}},
            )
            assert res_err.status_code == 200
            assert res_err.json()["via"] == "ismart"
            assert res_err.json()["fallbackReason"] == "error"
            assert ismart_calls[-1][2]["targetSoc"] == 80

            # 6. Timeout -> falls back to iSmart (filling currentLimitA=0 from live_hub acCurrentCode=4!)
            mode["behavior"] = "timeout"
            res_to = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "target_soc", "targetSoc": 90}},
            )
            assert res_to.status_code == 200
            assert res_to.json()["via"] == "ismart"
            assert res_to.json()["fallbackReason"] == "timeout"
            assert ismart_calls[-1][2]["currentLimitA"] == 0

            # 7. Disconnect mid-flight -> falls back to iSmart
            mode["behavior"] = "disconnect"
            res_dc = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "climate_off"}},
            )
            assert res_dc.status_code == 200
            assert res_dc.json()["via"] == "ismart"
            assert res_dc.json()["fallbackReason"] == "disconnected"
        finally:
            stop_ev.set()
            t.join(timeout=3.0)

        assert not thread_errors, f"Vehicle WS thread errors: {thread_errors}"


def test_saic_client_steering_wheel_heat_zero_string_bug(monkeypatch: pytest.MonkeyPatch) -> None:
    saic = SaicClient(region="TR", username="user@example.com", password="pw", token="fake-token")
    calls: list[tuple[str, str, list[tuple[int, list[int]]] | None]] = []

    async def fake_send_control(vin_hash: str, req_type: str, params: list[tuple[int, list[int]]] | None) -> None:
        calls.append((vin_hash, req_type, params))

    monkeypatch.setattr(saic, "_send_control", fake_send_control)
    asyncio.run(saic.execute_command(VIN, "steering_wheel_heat", {"seatLeft": "0", "steeringHeat": "1"}))
    assert calls[-1] == (sha256_hex(VIN), "8", [(24, [1])])
    asyncio.run(saic.execute_command(VIN, "steering_wheel_heat", {"seatLeft": 1, "steeringHeat": 0}))
    assert calls[-1] == (sha256_hex(VIN), "8", [(24, [0])])


def test_logout_and_device_key_revoke_disconnect_active_ws(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        key_id, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}

        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
            assert vws.receive_json()["type"] == "stream"
            assert client.delete(f"/api/v1/device-keys/{key_id}", headers=auth).status_code == 200
            with pytest.raises(WebSocketDisconnect) as exc_v:
                vws.receive_json()
            assert exc_v.value.code == 4401

        with client.websocket_connect(f"/api/v1/live/ws?vin={VIN}", headers=auth) as cws:
            assert cws.receive_json()["type"] == "status"
            assert client.post("/api/v1/logout", headers=auth).status_code == 200
            with pytest.raises(WebSocketDisconnect) as exc_c:
                cws.receive_json()
            assert exc_c.value.code == 4401


def test_slow_and_dead_viewers_non_blocking_eviction_and_command_rpc() -> None:
    async def scenario() -> None:
        from app.live_hub import HEATED_SEATS_COMMAND_TIMEOUT_S

        hub = LiveHub()

        class FakeVehicleWs:
            def __init__(self) -> None:
                self.sent: list[dict[str, Any]] = []

            async def send_text(self, text: str) -> None:
                self.sent.append(json.loads(text))

            async def close(self, code: int = 1000, reason: str = "") -> None:
                return None

        class SlowViewerWs:
            def __init__(self, delay_s: float) -> None:
                self.delay_s = delay_s
                self.sent: list[dict[str, Any]] = []
                self.closed = False

            async def send_text(self, text: str) -> None:
                await asyncio.sleep(self.delay_s)
                self.sent.append(json.loads(text))

            async def close(self, code: int = 1000, reason: str = "") -> None:
                self.closed = True

        class DeadViewerWs:
            def __init__(self) -> None:
                self.closed = False

            async def send_text(self, text: str) -> None:
                raise RuntimeError("broken pipe")

            async def close(self, code: int = 1000, reason: str = "") -> None:
                self.closed = True

        vws = FakeVehicleWs()
        vconn = await hub.register_vehicle(VIN, vws, device_key_id="dk1")
        assert vws.sent[-1] == {"type": "stream", "enabled": False, "hz": 1}

        slow_ws = SlowViewerWs(delay_s=5.0)
        dead_ws = DeadViewerWs()
        fast_ws = SlowViewerWs(delay_s=0.0)

        slow_v = await hub.add_viewer(slow_ws, token_hash="h1", vin=VIN)
        dead_v = await hub.add_viewer(dead_ws, token_hash="h2", vin=VIN)
        fast_v = await hub.add_viewer(fast_ws, token_hash="h3", vin=VIN)
        assert slow_v is not None and dead_v is not None and fast_v is not None
        assert vws.sent[-1] == {"type": "stream", "enabled": True, "hz": 1}

        # Push multiple frames quickly: on_live_frame must never block on slow viewer
        base_ts = time.time() * 1000.0
        t0 = time.monotonic()
        for i in range(5):
            await hub.on_live_frame(VIN, {"ts": base_ts + i * 1000.0, "speedKmh": 30 + i})
        elapsed = time.monotonic() - t0
        assert elapsed < 0.1, f"on_live_frame blocked for {elapsed:.3f}s"

        # Command RPC succeeds rapidly even while slow viewer is stalled in send_text
        async def respond_cmd() -> dict[str, Any]:
            for _ in range(50):
                cmds = [m for m in vws.sent if m.get("type") == "command"]
                if cmds:
                    req = cmds[-1]
                    await hub.resolve_command_result(
                        VIN,
                        {"requestId": req["requestId"], "vin": VIN, "status": "ok", "verified": True},
                        conn_id=vconn.conn_id,
                    )
                    return req
                await asyncio.sleep(0.01)
            raise AssertionError("Command envelope not sent")

        cmd_task = asyncio.create_task(hub.send_vehicle_command(VIN, "climate_on", {"temperatureC": 22}))
        req_sent = await respond_cmd()
        cmd_res = await cmd_task
        assert cmd_res["status"] == "ok" and req_sent["command"] == "climate_on"

        # Dead viewer is evicted quickly; fast viewer receives latest frame
        await asyncio.sleep(0.05)
        assert dead_v.conn_id not in hub._viewers
        assert dead_ws.closed is True
        assert fast_ws.sent and fast_ws.sent[-1]["data"]["speedKmh"] == 34

        # Wait past VIEWER_SEND_TIMEOUT_S (2.0s) for slow viewer eviction
        await asyncio.sleep(2.3)
        assert slow_v.conn_id not in hub._viewers
        assert slow_ws.closed is True
        # Fast viewer still healthy -> stream remains enabled (check stream msgs specifically)
        assert hub.viewer_count(VIN) == 1
        stream_msgs = [m for m in vws.sent if m.get("type") == "stream"]
        assert stream_msgs[-1] == {"type": "stream", "enabled": True, "hz": 1}

        # Removing last healthy viewer disables stream
        await hub.remove_viewer(fast_v.conn_id)
        assert hub.viewer_count(VIN) == 0
        assert [m for m in vws.sent if m.get("type") == "stream"][-1] == {"type": "stream", "enabled": False, "hz": 1}

        # Solo slow viewer eviction flips stream.enabled back to False automatically
        solo_ws = SlowViewerWs(delay_s=5.0)
        solo_v = await hub.add_viewer(solo_ws, token_hash="h4", vin=VIN)
        assert solo_v is not None
        assert [m for m in vws.sent if m.get("type") == "stream"][-1] == {"type": "stream", "enabled": True, "hz": 1}
        await hub.on_live_frame(VIN, {"ts": base_ts + 10_000.0, "speedKmh": 12})
        await asyncio.sleep(2.3)
        assert solo_v.conn_id not in hub._viewers
        assert solo_ws.closed is True
        assert hub.viewer_count(VIN) == 0
        assert [m for m in vws.sent if m.get("type") == "stream"][-1] == {"type": "stream", "enabled": False, "hz": 1}

        # Also verify heated_seats default timeout constant is 10.0s (not 5.0s)
        assert HEATED_SEATS_COMMAND_TIMEOUT_S == 10.0
        await hub.close_all()

    asyncio.run(scenario())


def test_sync_stream_states_concurrent_churn_consistency() -> None:
    async def scenario() -> None:
        hub = LiveHub()

        class DelayedVehicleWs:
            def __init__(self) -> None:
                self.sent: list[dict[str, Any]] = []

            async def send_text(self, text: str) -> None:
                await asyncio.sleep(0.03)
                self.sent.append(json.loads(text))

            async def close(self, code: int = 1000, reason: str = "") -> None:
                return None

        class NoopViewerWs:
            async def send_text(self, text: str) -> None:
                return None

            async def close(self, code: int = 1000, reason: str = "") -> None:
                return None

        vws = DelayedVehicleWs()
        await hub.register_vehicle(VIN, vws, device_key_id="dk1")
        vws.sent.clear()

        add_task = asyncio.create_task(hub.add_viewer(NoopViewerWs(), token_hash="h1", vin=VIN))
        await asyncio.sleep(0.005)
        # Remove viewer while add_viewer's stream=True send is still in flight
        viewers = list(hub._viewers.keys())
        assert len(viewers) == 1
        rm_task = asyncio.create_task(hub.remove_viewer(viewers[0]))
        await asyncio.gather(add_task, rm_task)

        assert hub.viewer_count(VIN) == 0
        assert vws.sent, "Expected serialized stream state messages"
        assert vws.sent[-1] == {"type": "stream", "enabled": False, "hz": 1}
        await hub.close_all()

    asyncio.run(scenario())


def test_invalid_command_params_max_strings_conflicts_and_heated_seats_timeout(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from app.main import _normalize_command_payload

    # Direct _normalize_command_payload strips garbage and parses MAX/unit strings
    ws_p, is_p = _normalize_command_payload("climate_on", {"temperature": "abc"})
    assert ws_p == {} and "temperature" not in is_p and "temperatureC" not in is_p
    ws_p, is_p = _normalize_command_payload("climate_on", {"temperature": "Infinity"})
    assert ws_p == {} and "temperature" not in is_p

    for raw_max in ("MAX", " max ", "0A", "0 A", "0", 0):
        ws_p, is_p = _normalize_command_payload("charge_current", {"currentLimitA": raw_max})
        assert ws_p == {"currentLimitA": 0, "acCurrentCode": 4}
        assert is_p["currentLimitA"] == 0 and is_p["acCurrentCode"] == 4

    for raw_val, amps, code in (("6A", 6, 1), ("8 A", 8, 2), ("16a", 16, 3)):
        ws_p, is_p = _normalize_command_payload("charge_current", {"currentLimitA": raw_val})
        assert ws_p == {"currentLimitA": amps, "acCurrentCode": code}
        assert is_p["currentLimitA"] == amps and is_p["acCurrentCode"] == code

    ws_p, is_p = _normalize_command_payload("charge_current", {"currentLimitA": 6, "acCurrentCode": 4})
    assert ws_p == {} and "currentLimitA" not in is_p and "acCurrentCode" not in is_p

    # SaicClient defensive guard on climate_on non-finite temperature
    saic = SaicClient(region="TR", username="user@example.com", password="pw", token="fake-token")
    saic_calls: list[Any] = []

    async def fake_send_control(vin_hash: str, req_type: str, params: Any) -> None:
        saic_calls.append((vin_hash, req_type, params))

    monkeypatch.setattr(saic, "_send_control", fake_send_control)
    for bad_temp in ("abc", "Infinity", "NaN", float("inf"), float("nan")):
        asyncio.run(saic.execute_command(VIN, "climate_on", {"temperature": bad_temp}))
        assert saic_calls[-1][2][1] == (20, [22 - 14])

    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        _, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}
        db = client.app.state.db
        poller = client.app.state.poller
        hub: LiveHub = client.app.state.live_hub
        db.upsert_vehicle({"vin": VIN, "name": "MG4"})
        # Seed older 16A sample and newer MAX (acCurrentCode=4, limit omitted) sample
        db.upsert_sample({"vin": VIN, "ts": 1_800_000_000_000.0, "source": "live", "chargeCurrentLimitA": 16})
        db.upsert_sample({"vin": VIN, "ts": 1_800_000_010_000.0, "source": "live", "acCurrentCode": 4})

        ismart_calls: list[tuple[str, str, dict[str, Any]]] = []

        class FakeSaic:
            async def execute_command(self, vin: str, command: str, extra: dict[str, Any] | None = None) -> str:
                ismart_calls.append((vin, command, dict(extra or {})))
                return "ok"

        monkeypatch.setattr(poller, "build_client", lambda: FakeSaic())

        # Invalid numeric params -> HTTP 400 invalid_param, zero 500s, zero iSmart calls
        for cmd, extra in (
            ("climate_on", {"temperature": "abc"}),
            ("climate_on", {"temperature": "Infinity"}),
            ("climate_on", {"temperatureC": "NaN"}),
            ("defrost", {"temperature": "Infinity"}),
            ("target_soc", {"targetSoc": "Infinity"}),
            ("target_soc", {"targetSoc": "NaN"}),
            ("target_soc", {"targetSoc": "abc"}),
            ("target_soc", {"targetSoc": "   "}),
            ("charge_current", {"currentLimitA": "MAXA"}),
            ("charge_current", {"currentLimitA": "Infinity"}),
            ("charge_current", {"currentLimitA": "   "}),
            ("charge_current", {"currentLimitA": 12}),
            ("charge_current", {"currentLimitA": 6, "acCurrentCode": 4}),
            ("heated_seats", {"seatLeft": "Infinity"}),
            ("heated_seats", {"seatRight": "1.5"}),
            ("heated_seats_rear", {"seatLeft": "abc"}),
            ("heated_seats_rear", {"seatLeft": "Infinity"}),
            ("heated_seats_rear", {"seatRight": "1.5"}),
            ("steering_wheel_heat", {"steeringHeat": "abc"}),
            ("steering_wheel_heat", {"steeringHeat": "Infinity"}),
            ("steering_wheel_heat", {"steeringHeat": {"x": 1}}),
        ):
            r = client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": cmd, **extra}},
            )
            assert r.status_code == 400, f"{cmd} {extra} -> {r.status_code} {r.text}"
            assert r.json()["error"] == "invalid_param"
        assert len(ismart_calls) == 0

        # target_soc iSmart fallback uses DB acCurrentCode==4 -> currentLimitA=0 (not older 16A)
        r_soc = client.post(
            "/api/mobile/action",
            headers=auth,
            json={"action": "command", "payload": {"vin": VIN, "command": "target_soc", "targetSoc": 90}},
        )
        assert r_soc.status_code == 200
        assert ismart_calls[-1][2]["currentLimitA"] == 0

        # Verify heated_seats passes timeout_s=10.0 while other commands pass None (default 5.0s)
        recorded_timeouts: list[tuple[str, float | None]] = []
        orig_send = hub.send_vehicle_command

        async def spy_send(vin: str, command: str, params: dict[str, Any] | None = None, timeout_s: float | None = None) -> dict[str, Any]:
            recorded_timeouts.append((command, timeout_s))
            return {"status": "ok", "requestId": "req1", "verified": True, "message": "ok"}

        monkeypatch.setattr(hub, "send_vehicle_command", spy_send)
        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
            assert vws.receive_json()["type"] == "stream"
            assert client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "heated_seats", "seatLeft": 2, "seatRight": 1}},
            ).status_code == 200
            assert client.post(
                "/api/mobile/action",
                headers=auth,
                json={"action": "command", "payload": {"vin": VIN, "command": "charge_current", "currentLimitA": "MAX"}},
            ).status_code == 200
        monkeypatch.setattr(hub, "send_vehicle_command", orig_send)
        assert recorded_timeouts == [("heated_seats", 10.0), ("charge_current", None)]


def test_out_of_order_frames_sentinels_tyres_mask_max_and_bogus_cmd_result() -> None:
    from app.live_hub import VHAL_PRIORITY_FIELDS

    # Sentinel tightening: doorsOpen 0..4, hvacFanLevel 0..10, bool rejected, hvacLoopMode 0..2, hvacAirFlow 0..6
    norm = normalize_live_frame(
        {
            "ts": 1_800_000_010_000.0,
            "doorsOpen": 15,
            "hvacFanLevel": 15,
            "hvacLoopMode": "RECIRC",
            "hvacAirFlow": "FACE",
            "seatHeatLeft": True,
            "acCurrentCode": 4,
            "chargeCurrentLimitA": 0,
            "charging": 1,
            "currentA": -20.0,
            "powerKw": -8.0,
            "voltageV": 400.0,
        }
    )
    assert "doorsOpen" not in norm
    assert "hvacFanLevel" not in norm
    assert "hvacLoopMode" not in norm
    assert "hvacAirFlow" not in norm
    assert "seatHeatLeft" not in norm
    assert norm["acCurrentCode"] == 4
    assert "chargeCurrentLimitA" not in norm
    assert norm["chargingCurrentA"] == 20.0
    assert norm["chargingPowerKw"] == 8.0

    for bad_doors in (5, 15, 16, True, False):
        assert "doorsOpen" not in normalize_live_frame({"ts": 1_800_000_010_000.0, "doorsOpen": bad_doors})
        assert normalize_point({"ts": 1_800_000_010_000.0, "doorsOpen": bad_doors})["doors_open"] is None
    assert normalize_live_frame({"ts": 1_800_000_010_000.0, "hvacFanLevel": 10})["hvacFanLevel"] == 10
    assert normalize_live_frame({"ts": 1_800_000_010_000.0, "hvacLoopMode": 1, "hvacAirFlow": 6})["hvacAirFlow"] == 6
    pt_bad = normalize_point(
        {
            "ts": 1_800_000_010_000.0,
            "hvacFanLevel": 15,
            "hvacLoopMode": "RECIRC",
            "hvacAirFlow": "FACE",
            "acCurrentCode": 4,
            "chargeCurrentLimitA": 0,
            "seatHeatRight": False,
        }
    )
    assert pt_bad is not None
    assert pt_bad["hvac_fan_level"] is None
    assert pt_bad["hvac_loop_mode"] is None
    assert pt_bad["hvac_air_flow"] is None
    assert pt_bad["charge_current_limit_a"] is None
    assert pt_bad["seat_heat_right"] is None

    # doorsOpen 1 -> 2 without mask clears stale mask=1; 1 -> 1 preserves mask=1
    m_changed = merge_vhal_over_sample(
        {"vin": VIN, "ts": 1_800_000_000_000.0, "doorsOpen": 1, "doorsOpenMask": 1, "chargeCurrentLimitA": 16},
        {"vin": VIN, "ts": 1_800_000_005_000.0, "doorsOpen": 2, "acCurrentCode": 4, "chargeCurrentLimitA": 0},
        mg4_connected=True,
    )
    assert m_changed is not None
    assert m_changed["doorsOpen"] == 2
    assert m_changed["doorsOpenMask"] is None
    assert "chargeCurrentLimitA" not in m_changed

    m_same = merge_vhal_over_sample(
        {"vin": VIN, "ts": 1_800_000_000_000.0, "doorsOpen": 1, "doorsOpenMask": 1},
        {"vin": VIN, "ts": 1_800_000_005_000.0, "doorsOpen": 1},
        mg4_connected=True,
    )
    assert m_same is not None and m_same["doorsOpenMask"] == 1

    # frame_to_latest1hz projects ALL VHAL_PRIORITY_FIELDS without dropping new fields
    sample_full: dict[str, Any] = {
        "vin": VIN,
        "ts": 1_800_000_010_000.0,
        "lat": 41.0,
        "lon": 29.0,
        "heading": 120.0,
        "altitudeM": 50.0,
        "speedKmh": 42.0,
        "powerKw": 5.0,
        "soc": 77.0,
        "rangeKm": 310.0,
        "odometerKm": 12345.0,
        "voltageV": 400.0,
        "currentA": 12.5,
        "battTempC": 22.0,
        "extTempC": 14.0,
        "intTempC": 21.0,
        "sohPct": 99.0,
        "consumedKwh": 10.0,
        "regenKwh": 2.0,
        "ready": 1,
        "readySessionId": "rs1",
        "driveMode": "NORMAL",
        "regenLevel": "HIGH",
        "gear": "D",
        "inPark": 0,
        "onePedal": 1,
        "climateOn": 1,
        "hvacSetpointC": 22.0,
        "hvacFanLevel": 4,
        "hvacAcOn": 1,
        "hvacAutoOn": 0,
        "hvacEcoOn": 1,
        "hvacLoopMode": 1,
        "hvacDefrostFront": 0,
        "hvacDefrostRear": 1,
        "hvacAirFlow": 3,
        "seatHeatLeft": 2,
        "seatHeatRight": 1,
        "steeringHeat": 1,
        "batteryHeat": 0,
        "charging": 1,
        "isDc": 0,
        "chargeCode": 1,
        "gunConnected": 1,
        "targetSoc": 80.0,
        "chargeCurrentLimitA": 16,
        "acCurrentCode": 3,
        "chargeCurrentLimitLabel": "16A",
        "chargePortLocked": 1,
        "chargingPowerKw": 7.0,
        "chargingVoltageV": 230.0,
        "chargingCurrentA": 30.0,
        "locked": 0,
        "doorsOpen": 1,
        "tyreFlBar": 2.5,
        "tyreFrBar": 2.5,
        "tyreRlBar": 2.5,
        "tyreRrBar": 2.5,
        "tyreFlTempC": 25.0,
        "tyreFrTempC": 25.0,
        "tyreRlTempC": 25.0,
        "tyreRrTempC": 25.0,
    }
    assert set(sample_full.keys()) - {"vin", "ts"} == set(VHAL_PRIORITY_FIELDS)
    proj = frame_to_latest1hz(sample_full, {"trip_id": "t9", "charge_id": "c9"})
    assert proj is not None
    assert proj["trip_id"] == "t9" and proj["charge_id"] == "c9"
    for expected_key in (
        "climate_on",
        "hvac_fan_level",
        "hvac_ac_on",
        "hvac_auto_on",
        "hvac_eco_on",
        "hvac_loop_mode",
        "hvac_defrost_front",
        "hvac_defrost_rear",
        "hvac_air_flow",
        "seat_heat_left",
        "seat_heat_right",
        "steering_heat",
        "battery_heat",
        "charge_code",
        "gun_connected",
        "target_soc",
        "charge_current_limit_a",
        "ac_current_code",
        "charge_current_limit_label",
        "charge_port_locked",
        "charging_power_kw",
        "charging_voltage_v",
        "charging_current_a",
        "locked",
        "doors_open",
        "gear",
        "in_park",
        "one_pedal",
    ):
        assert expected_key in proj, f"Missing projected key: {expected_key}"

    # MAX + charging=0 clearing in frame_to_latest1hz
    proj_cleared = frame_to_latest1hz(
        {"vin": VIN, "ts": 1_800_000_020_000.0, "acCurrentCode": 4, "charging": 0},
        proj,
    )
    assert proj_cleared is not None
    assert "charge_current_limit_a" not in proj_cleared
    assert "charging_power_kw" not in proj_cleared
    assert "charging_voltage_v" not in proj_cleared
    assert "charging_current_a" not in proj_cleared

    async def hub_scenario() -> None:
        hub = LiveHub()
        # Out-of-order frame guard (including charging=0 and acCurrentCode=4 clearing)
        await hub.on_live_frame(
            VIN,
            {
                "ts": 1_800_000_010_000.0,
                "speedKmh": 80.0,
                "locked": 0,
                "charging": 1,
                "chargingPowerKw": 7.0,
                "acCurrentCode": 3,
                "chargeCurrentLimitA": 16,
            },
        )
        # Delayed older frame must not regress fields or pop charging metrics / limitA
        merged_ooo = await hub.on_live_frame(
            VIN,
            {
                "ts": 1_800_000_005_000.0,
                "speedKmh": 20.0,
                "locked": 1,
                "charging": 0,
                "acCurrentCode": 4,
            },
        )
        assert merged_ooo["speedKmh"] == 80.0
        assert merged_ooo["locked"] == 0
        assert merged_ooo["charging"] == 1
        assert merged_ooo["chargingPowerKw"] == 7.0
        assert merged_ooo["acCurrentCode"] == 3
        assert merged_ooo["chargeCurrentLimitA"] == 16
        assert merged_ooo["sensorTs"]["speedKmh"] == 1_800_000_010_000.0

        # Delayed frame omitting speedKmh must NOT leak placeholder tyres using stale 80 km/h
        merged_tyre = await hub.on_live_frame(
            VIN,
            {
                "ts": 1_800_000_012_000.0,
                "tyreFlBar": 2.20,
                "tyreFrBar": 2.20,
                "tyreRlBar": 2.20,
                "tyreRrBar": 2.20,
                "tyreFlTempC": 30.0,
                "tyreFrTempC": 30.0,
                "tyreRlTempC": 30.0,
                "tyreRrTempC": 30.0,
            },
        )
        assert "tyreFlBar" not in merged_tyre
        assert "tyreFlTempC" not in merged_tyre

        # Newer charging=0 clears metrics; subsequent delayed charging=1+powerKw cannot sneak back in
        await hub.on_live_frame(VIN, {"ts": 1_800_000_020_000.0, "charging": 0})
        after_chg0 = await hub.on_live_frame(
            VIN,
            {"ts": 1_800_000_015_000.0, "charging": 1, "chargingPowerKw": 6.5},
        )
        assert after_chg0["charging"] == 0
        assert "chargingPowerKw" not in after_chg0

        # Bogus requestId in resolve_command_result must NOT mutate live_hub or bump last_seen_ms
        class DummyWs:
            async def send_text(self, text: str) -> None:
                return None

            async def close(self, code: int = 1000, reason: str = "") -> None:
                return None

        conn = await hub.register_vehicle(VIN, DummyWs(), device_key_id="dk1")
        conn.last_seen_ms = 1234.0
        ok = await hub.resolve_command_result(
            VIN,
            {
                "requestId": "bogus-req-id",
                "vin": VIN,
                "status": "ok",
                "liveState": {"soc": 11.0},
            },
            conn_id=conn.conn_id,
        )
        assert ok is False
        assert hub.get_field(VIN, "soc") is None
        assert conn.last_seen_ms == 1234.0
        await hub.close_all()

    asyncio.run(hub_scenario())


def test_ws_ping_nan_emits_strict_rfc8259_json(tmp_path: Path) -> None:
    def reject_constant(token: str) -> Any:
        raise ValueError(f"Non-standard JSON constant: {token}")

    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        _, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}

        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
            assert vws.receive_json()["type"] == "stream"
            vws.send_text('{"type":"ping","ts":NaN}')
            raw = vws.receive_text()
            parsed = json.loads(raw, parse_constant=reject_constant)
            assert parsed == {"type": "pong"}

        with client.websocket_connect(f"/api/v1/live/ws?vin={VIN}", headers=auth) as cws:
            assert cws.receive_json()["type"] == "status"
            cws.send_text('{"type":"ping","ts":Infinity}')
            raw = cws.receive_text()
            parsed = json.loads(raw, parse_constant=reject_constant)
            assert parsed == {"type": "pong"}


def test_max_clearing_stale_merge_and_label_only() -> None:
    from app.live_hub import merge_vhal_over_sample

    # 1. normalize_live_frame clears chargeCurrentLimitA on label-only MAX
    norm = normalize_live_frame(
        {"ts": 1_800_000_000_000.0, "chargeCurrentLimitLabel": "max", "chargeCurrentLimitA": 16}
    )
    assert norm["chargeCurrentLimitLabel"] == "MAX"
    assert norm.get("chargeCurrentLimitA") is None

    # 2. merge_vhal_over_sample drops stale live chargeCurrentLimitA=16 when DB has acCurrentCode=4
    merged_db_max = merge_vhal_over_sample(
        {"vin": VIN, "ts": 200_000.0, "acCurrentCode": 4},
        {"vin": VIN, "ts": 100_000.0, "chargeCurrentLimitA": 16},
        mg4_connected=True,
    )
    assert merged_db_max["acCurrentCode"] == 4
    assert "chargeCurrentLimitA" not in merged_db_max

    # 3. merge_vhal_over_sample clears stale DB chargeCurrentLimitA=16 on label-only MAX live frame
    merged_lbl_max = merge_vhal_over_sample(
        {"vin": VIN, "ts": 100_000.0, "chargeCurrentLimitA": 16},
        {"vin": VIN, "ts": 200_000.0, "chargeCurrentLimitLabel": "MAX"},
        mg4_connected=True,
    )
    assert merged_lbl_max["chargeCurrentLimitLabel"] == "MAX"
    assert "chargeCurrentLimitA" not in merged_lbl_max

    # 4. frame_to_latest1hz clears charge_current_limit_a on label-only MAX
    proj = frame_to_latest1hz(
        {"vin": VIN, "ts": 200_000.0, "chargeCurrentLimitLabel": "MAX"},
        {"vin": VIN, "ts": 100_000.0, "charge_current_limit_a": 16},
    )
    assert proj is not None
    assert "charge_current_limit_a" not in proj

    # 5. LiveHub._merge_and_store_frame clears stale 16A on label-only MAX and blocks delayed 16A
    async def run_hub() -> None:
        hub = LiveHub()
        await hub.on_live_frame(VIN, {"ts": 1_800_000_000_000.0, "chargeCurrentLimitA": 16, "acCurrentCode": 3})
        after_max = await hub.on_live_frame(VIN, {"ts": 1_800_000_005_000.0, "chargeCurrentLimitLabel": "MAX"})
        assert after_max["chargeCurrentLimitLabel"] == "MAX"
        assert "chargeCurrentLimitA" not in after_max
        after_delayed = await hub.on_live_frame(VIN, {"ts": 1_800_000_002_000.0, "chargeCurrentLimitA": 16})
        assert "chargeCurrentLimitA" not in after_delayed
        await hub.close_all()

    asyncio.run(run_hub())


def test_legacy_mg4control_batt_temp_stripped_on_ws_and_batch(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _token, auth = _login(client)
        _key_id, dev_key = _create_device_key(client, auth, vin=VIN)
        dev_headers = {"X-Device-Key": dev_key}

        with client.websocket_connect(f"/api/v1/live/ws?vin={VIN}", headers=auth) as cws:
            _ = cws.receive_json()  # initial status
            with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers=dev_headers) as vws:
                _ = vws.receive_json()  # stream=false
                vws.send_json({"type": "hello", "vin": VIN, "version": "2.7.3.0", "allowRemoteCommands": True})
                _ = vws.receive_json()  # stream=true
                _ = cws.receive_json()  # status connected=true

                # Legacy 2.7.3.0 live frame has battTempC stripped
                vws.send_json(
                    {
                        "type": "live_frame",
                        "vin": VIN,
                        "ts": 1_800_000_001_000.0,
                        "data": {"ts": 1_800_000_001_000.0, "soc": 62.0, "battTempC": 5.6, "extTempC": 19.0},
                    }
                )
                msg = cws.receive_json()
                assert msg["type"] == "live_frame"
                assert msg["data"]["soc"] == 62.0
                assert msg["data"].get("battTempC") is None
                assert msg["data"]["extTempC"] == 19.0

                # HTTP batch while 2.7.3.0 is connected also strips battTempC
                r_old = client.post(
                    "/api/ingest/mg4control/batch",
                    headers=dev_headers,
                    json={
                        "vin": VIN,
                        "points": [
                            {"ts": 1_800_000_002_000.0, "charging": 1, "soc": 62.0, "powerKw": -7.0, "battTempC": 5.6}
                        ],
                    },
                )
                assert r_old.status_code == 200
                db = client.app.state.db  # type: ignore[attr-defined]
                row_old = db.query_one("SELECT batt_temp_c FROM telemetry_1hz WHERE ts = ?", (1_800_000_002_000.0,))
                assert row_old["batt_temp_c"] is None

                # Updated 2.7.3.1 (or future OBD2) preserves valid battTempC
                vws.send_json({"type": "hello", "vin": VIN, "version": "2.7.3.1", "allowRemoteCommands": True})
                _ = vws.receive_json()  # stream=true
                vws.send_json(
                    {
                        "type": "live_frame",
                        "vin": VIN,
                        "ts": 1_800_000_003_000.0,
                        "data": {"ts": 1_800_000_003_000.0, "soc": 63.0, "battTempC": 21.5},
                    }
                )
                msg_new = cws.receive_json()
                assert msg_new["type"] == "live_frame"
                assert msg_new["data"]["battTempC"] == 21.5

                r_new = client.post(
                    "/api/ingest/mg4control/batch",
                    headers=dev_headers,
                    json={
                        "vin": VIN,
                        "points": [
                            {"ts": 1_800_000_004_000.0, "charging": 1, "soc": 63.0, "powerKw": -7.0, "battTempC": 22.0}
                        ],
                    },
                )
                assert r_new.status_code == 200
                row_new = db.query_one("SELECT batt_temp_c FROM telemetry_1hz WHERE ts = ?", (1_800_000_004_000.0,))
                assert row_new["batt_temp_c"] == 22.0




def test_destination_latest_only_and_ack(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        _, key = _create_device_key(client, auth)
        db = client.app.state.db
        db.execute("INSERT OR IGNORE INTO vehicles(vin) VALUES (?)", (VIN,))
        path = f"/api/v1/vehicles/{VIN}/destination"
        url = "https://maps.apple.com/?ll=40,30&name=A%20B"
        assert client.post(path, json={"url": url}).status_code in (401, 403)
        for bad in ["http://maps.apple.com/", "https://maps.apple.com.evil.test/",
                    "https://maps.apple.com@localhost/", "https://localhost/", "x" * 4100]:
            assert client.post(path, headers=auth, json={"url": bad}).status_code == 422
        def send(link):
            assert client.post(path, headers=auth, json={"url": link}).json() == {"ok": True}
        send("https://maps.app.goo.gl/abc")
        send(url)
        with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={VIN}", headers={"X-Device-Key": key}) as ws:
            assert ws.receive_json()["type"] == "stream"
            hello = {"type": "hello", "vin": VIN, "acceptsDestination": True}
            ws.send_json({**hello, "allowRemoteCommands": False})
            assert ws.receive_json()["type"] == "stream"
            ws.send_json({**hello, "allowRemoteCommands": True})
            assert ws.receive_json()["type"] == "stream"
            first = ws.receive_json()
            assert first["url"] == url and first["vin"] == VIN
            send("https://yandex.com.tr/maps/-/abc")
            second = ws.receive_json()
            assert second["type"] == "destination" and second["id"] != first["id"]
            for item in (first, second):
                ws.send_json({"type": "destination_ack", "id": item["id"]})
                ws.send_json({"type": "ping", "ts": 42})
                assert ws.receive_json()["type"] == "pong"
                assert bool(db.query_one("SELECT 1 FROM pending_destinations")) == (item == first)


def test_destination_expiry_and_vin_isolation(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        _, auth = _login(client)
        db = client.app.state.db
        path = f"/api/v1/vehicles/{VIN}/destination"
        payload = {"url": "https://www.google.com/maps/place/example"}
        assert client.post(path, headers=auth, json=payload).status_code == 404
        db.execute("INSERT INTO vehicles(vin) VALUES (?)", (VIN,))
        assert client.post(path, headers=auth, json=payload).status_code == 200
        for vin in (VIN2, VIN):
            _, key = _create_device_key(client, auth, vin)
            if vin == VIN:
                db.execute("UPDATE pending_destinations SET expires_at=0")
            with client.websocket_connect(f"/api/ingest/mg4control/ws?vin={vin}", headers={"X-Device-Key": key}) as ws:
                assert ws.receive_json()["type"] == "stream"
                ws.send_json({"type": "hello", "vin": vin, "acceptsDestination": True})
                assert ws.receive_json()["type"] == "stream"
                ws.send_json({"type": "ping", "ts": 42})
                assert ws.receive_json()["type"] == "pong"
                assert bool(db.query_one("SELECT 1 FROM pending_destinations")) == (vin == VIN2)
