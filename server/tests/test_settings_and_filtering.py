from __future__ import annotations

import sys
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.config import load_config  # noqa: E402
from app.main import create_app  # noqa: E402
from app.telemetry import get_trip_detail, ingest_batch  # noqa: E402

VIN = "LSJWH409XPN777777"


def _make_client(tmp_path: Path, extra_cfg: dict[str, object] | None = None) -> TestClient:
    cfg: dict[str, object] = {
        "data_dir": str(tmp_path),
        "admin_email": "owner@example.com",
        "admin_password": "strong-test-password",
        "disable_background": True,
    }
    if extra_cfg:
        cfg.update(extra_cfg)
    return TestClient(create_app(cfg))


def _login_headers(client: TestClient) -> dict[str, str]:
    res = client.post(
        "/api/mobile/login",
        json={"email": "owner@example.com", "password": "strong-test-password"},
    )
    assert res.status_code == 200
    return {"Authorization": f"Bearer {res.json()['token']}"}


def test_config_min_trip_and_zero_values(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> None:
    monkeypatch.delenv("MGT_MIN_TRIP_DISTANCE_KM", raising=False)
    monkeypatch.delenv("MGT_AC_PRICE_TRY", raising=False)
    monkeypatch.delenv("MGT_DC_PRICE_TRY", raising=False)
    cfg_default = load_config({"data_dir": str(tmp_path)})
    assert cfg_default.min_trip_distance_km == 0.3

    # Falsy 0 / 0.0 env values must not fall back to defaults
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "0.0")
    monkeypatch.setenv("MGT_AC_PRICE_TRY", "0")
    monkeypatch.setenv("MGT_DC_PRICE_TRY", "0.0")
    cfg_zero = load_config({"data_dir": str(tmp_path)})
    assert cfg_zero.min_trip_distance_km == 0.0
    assert cfg_zero.ac_price_try == 0.0
    assert cfg_zero.dc_price_try == 0.0

    # Clamping bounds and non-finite fallback
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "-2.5")
    assert load_config({"data_dir": str(tmp_path)}).min_trip_distance_km == 0.0
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "99.9")
    assert load_config({"data_dir": str(tmp_path)}).min_trip_distance_km == 50.0
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "nan")
    assert load_config({"data_dir": str(tmp_path)}).min_trip_distance_km == 0.3

    # Explicit falsy overrides must win over non-zero env vars
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "5.0")
    cfg_override = load_config(
        {
            "data_dir": str(tmp_path),
            "min_trip_distance_km": 0.0,
            "ac_price_try": 0.0,
            "poll_idle_min": 0,
        }
    )
    assert cfg_override.min_trip_distance_km == 0.0
    assert cfg_override.ac_price_try == 0.0
    assert cfg_override.poll_idle_min == 5


def test_settings_put_patch_validation_and_restart_persistence(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MGT_MIN_TRIP_DISTANCE_KM", raising=False)
    with _make_client(tmp_path) as client:
        auth = _login_headers(client)
        initial = client.get("/api/v1/settings", headers=auth)
        assert initial.status_code == 200
        assert initial.json()["settings"]["minTripDistanceKm"] == 0.3

        # PUT and PATCH accept valid boundary and normal values including 0.0
        for method, val in (("put", 0.0), ("patch", 0.3), ("put", 5.0), ("patch", 50.0), ("patch", 0.0)):
            res = getattr(client, method)("/api/v1/settings", headers=auth, json={"minTripDistanceKm": val})
            assert res.status_code == 200
            assert res.json()["settings"]["minTripDistanceKm"] == val
            check = client.get("/api/v1/settings", headers=auth)
            assert check.json()["settings"]["minTripDistanceKm"] == val

        # Partial PATCH preserves other fields including falsy 0.0 tariff
        res_ac = client.patch("/api/v1/settings", headers=auth, json={"acPriceTry": 0.0, "pollIdleMin": 30})
        assert res_ac.status_code == 200
        assert res_ac.json()["settings"]["acPriceTry"] == 0.0
        res_min = client.patch("/api/v1/settings", headers=auth, json={"minTripDistanceKm": 0.0})
        assert res_min.status_code == 200
        assert res_min.json()["settings"]["acPriceTry"] == 0.0
        assert res_min.json()["settings"]["pollIdleMin"] == 30
        assert res_min.json()["settings"]["minTripDistanceKm"] == 0.0

        # Out-of-range values return 422
        for method in ("put", "patch"):
            assert getattr(client, method)("/api/v1/settings", headers=auth, json={"minTripDistanceKm": -0.1}).status_code == 422
            assert getattr(client, method)("/api/v1/settings", headers=auth, json={"minTripDistanceKm": 50.1}).status_code == 422

    # Persisted 0.0 survives app restart even if env default is non-zero
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "4.0")
    with _make_client(tmp_path) as restarted:
        auth2 = _login_headers(restarted)
        s = restarted.get("/api/v1/settings", headers=auth2).json()["settings"]
        assert s["minTripDistanceKm"] == 0.0
        assert s["acPriceTry"] == 0.0
        assert s["pollIdleMin"] == 30

        # Persist non-zero value and verify across another restart
        assert restarted.patch("/api/v1/settings", headers=auth2, json={"minTripDistanceKm": 2.5}).status_code == 200

    with _make_client(tmp_path) as restarted2:
        auth3 = _login_headers(restarted2)
        assert restarted2.get("/api/v1/settings", headers=auth3).json()["settings"]["minTripDistanceKm"] == 2.5


def test_env_min_trip_distance_zero_is_honored_without_stored_settings(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("MGT_MIN_TRIP_DISTANCE_KM", "0.0")
    with _make_client(tmp_path) as client:
        auth = _login_headers(client)
        s = client.get("/api/v1/settings", headers=auth).json()["settings"]
        assert s["minTripDistanceKm"] == 0.0


def test_min_trip_read_time_filtering_across_endpoints(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("MGT_MIN_TRIP_DISTANCE_KM", raising=False)
    with _make_client(tmp_path) as client:
        auth = _login_headers(client)
        db = client.app.state.db
        cfg = client.app.state.cfg

        base_ms = 1_760_000_000_000.0
        # Trip 1: short 0.2 km trip
        short_pts = [
            {
                "ts": base_ms,
                "charging": 0,
                "odometerKm": 100.0,
                "speedKmh": 15.0,
                "powerKw": 5.0,
                "soc": 80.0,
                "consumedKwh": 0.0,
                "regenKwh": 0.0,
                "outsideTempC": 12.0,
                "battTempC": 20.0,
            },
            {
                "ts": base_ms + 60_000.0,
                "charging": 0,
                "odometerKm": 100.2,
                "speedKmh": 12.0,
                "powerKw": 4.0,
                "soc": 79.9,
                "consumedKwh": 0.05,
                "regenKwh": 0.0,
                "outsideTempC": 12.5,
                "battTempC": 20.5,
            },
        ]
        # Trip 2: normal 10.0 km trip (45 min later so segmented separately)
        normal_base = base_ms + 45 * 60_000.0
        normal_pts = [
            {
                "ts": normal_base,
                "charging": 0,
                "odometerKm": 100.2,
                "speedKmh": 60.0,
                "powerKw": 14.0,
                "soc": 79.9,
                "consumedKwh": 0.0,
                "regenKwh": 0.0,
                "outsideTempC": 15.0,
                "battTempC": 24.0,
            },
            {
                "ts": normal_base + 10 * 60_000.0,
                "charging": 0,
                "odometerKm": 110.2,
                "speedKmh": 60.0,
                "powerKw": 14.0,
                "soc": 75.0,
                "consumedKwh": 2.0,
                "regenKwh": 0.4,
                "outsideTempC": 16.0,
                "battTempC": 25.0,
            },
        ]
        res = ingest_batch(db, cfg, {"vin": VIN, "points": short_pts + normal_pts})
        assert res["tripsUpdated"] == 2

        # Also insert a trip row with NULL distance_km to verify COALESCE behavior
        with db.transaction() as conn:
            conn.execute(
                """
                INSERT INTO trips (
                    id, vin, source, start_ts, end_ts, distance_km, duration_s,
                    consumed_kwh, regen_kwh, net_kwh, cost_try, point_count, updated_at
                ) VALUES (?, ?, 'mg4control', ?, ?, NULL, 30, 0.1, 0.0, 0.1, 0.26, 2, ?)
                """,
                ("null-dist-trip", VIN, base_ms - 3_600_000.0, base_ms - 3_570_000.0, base_ms),
            )

        # Short trip avg_kwh_per_100km guard (< 0.3 km) must remain None
        short_row = db.query_one("SELECT distance_km, avg_kwh_per_100km FROM trips WHERE vin = ? AND distance_km = 0.2", (VIN,))
        assert short_row is not None
        assert short_row["avg_kwh_per_100km"] is None

        # Default threshold 0.3 hides 0.2 km and NULL trips across /trips, /overview, /health
        trips_default = client.get(f"/api/v1/trips?vin={VIN}", headers=auth).json()["trips"]
        assert len(trips_default) == 1
        assert trips_default[0]["distanceKm"] == 10.0

        ov_default = client.get(f"/api/v1/overview?vin={VIN}", headers=auth).json()["totals"]
        assert ov_default["tripCount"] == 1
        assert ov_default["distanceKm"] == 10.0

        health_default = client.get(f"/api/v1/health?vin={VIN}", headers=auth).json()["monthly"]
        assert len(health_default) == 1
        assert health_default[0]["tripCount"] == 1
        assert health_default[0]["distanceKm"] == 10.0

        # Query overrides
        assert len(client.get(f"/api/v1/trips?vin={VIN}&includeShort=true", headers=auth).json()["trips"]) == 3
        assert len(client.get(f"/api/v1/trips?vin={VIN}&minDistanceKm=0.0", headers=auth).json()["trips"]) == 3
        assert len(client.get(f"/api/v1/trips?vin={VIN}&minDistanceKm=5.0", headers=auth).json()["trips"]) == 1
        assert client.get(f"/api/v1/trips?vin={VIN}&minDistanceKm=-0.1", headers=auth).status_code == 422
        assert client.get(f"/api/v1/trips?vin={VIN}&minDistanceKm=50.1", headers=auth).status_code == 422

        # Setting minTripDistanceKm=0.0 restores all trips across /trips, /overview, and /health
        assert client.patch("/api/v1/settings", headers=auth, json={"minTripDistanceKm": 0.0}).status_code == 200
        assert len(client.get(f"/api/v1/trips?vin={VIN}", headers=auth).json()["trips"]) == 3
        ov_all = client.get(f"/api/v1/overview?vin={VIN}", headers=auth).json()["totals"]
        assert ov_all["tripCount"] == 3
        assert ov_all["distanceKm"] == 10.2
        health_all = client.get(f"/api/v1/health?vin={VIN}", headers=auth).json()["monthly"]
        assert health_all[0]["tripCount"] == 3
        assert health_all[0]["distanceKm"] == 10.2

        # Setting minTripDistanceKm=15.0 hides all trips without deleting rows
        assert client.patch("/api/v1/settings", headers=auth, json={"minTripDistanceKm": 15.0}).status_code == 200
        assert client.get(f"/api/v1/trips?vin={VIN}", headers=auth).json()["trips"] == []
        assert client.get(f"/api/v1/overview?vin={VIN}", headers=auth).json()["totals"]["tripCount"] == 0
        assert client.get(f"/api/v1/health?vin={VIN}", headers=auth).json()["monthly"] == []

        # Lowering back to 0.0 restores them again
        assert client.patch("/api/v1/settings", headers=auth, json={"minTripDistanceKm": 0.0}).status_code == 200
        assert len(client.get(f"/api/v1/trips?vin={VIN}", headers=auth).json()["trips"]) == 3


def test_backups_post_alias_matches_run(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        auth = _login_headers(client)
        r_alias = client.post("/api/v1/backups", headers=auth)
        assert r_alias.status_code == 200
        body_alias = r_alias.json()
        assert body_alias["ok"] is True
        assert set(body_alias["created"].keys()) == {"filename", "size", "createdAt"}
        assert len(body_alias["backups"]) >= 1

        dl = client.get(f"/api/v1/backups/{body_alias['created']['filename']}", headers=auth)
        assert dl.status_code == 200
        assert len(dl.content) > 50

        r_run = client.post("/api/v1/backups/run", headers=auth)
        assert r_run.status_code == 200
        body_run = r_run.json()
        assert body_run["ok"] is True
        assert set(body_run["created"].keys()) == {"filename", "size", "createdAt"}


def test_get_trip_detail_includes_outside_temp_c(tmp_path: Path) -> None:
    with _make_client(tmp_path) as client:
        auth = _login_headers(client)
        db = client.app.state.db
        cfg = client.app.state.cfg
        base_ms = 1_760_050_000_000.0
        pts = [
            {
                "ts": base_ms,
                "charging": 0,
                "odometerKm": 50.0,
                "speedKmh": 40.0,
                "soc": 70.0,
                "outsideTempC": 0.0,
                "battTempC": 18.0,
            },
            {
                "ts": base_ms + 60_000.0,
                "charging": 0,
                "odometerKm": 50.8,
                "speedKmh": 50.0,
                "soc": 69.5,
                "outsideTempC": -3.5,
                "battTempC": 18.5,
            },
            {
                "ts": base_ms + 120_000.0,
                "charging": 0,
                "odometerKm": 51.6,
                "speedKmh": 45.0,
                "soc": 69.0,
                "outsideTempC": None,
                "battTempC": None,
            },
        ]
        ingest_batch(db, cfg, {"vin": VIN, "points": pts})
        trip_id = str(db.query_one("SELECT id FROM trips WHERE vin = ?", (VIN,))["id"])

        detail = get_trip_detail(db, trip_id)
        assert detail is not None
        assert [p["outsideTempC"] for p in detail["points"]] == [0.0, -3.5, None]
        assert [p["battTempC"] for p in detail["points"]] == [18.0, 18.5, None]

        api_res = client.get(f"/api/v1/trips/{trip_id}", headers=auth)
        assert api_res.status_code == 200
        api_pts = api_res.json()["points"]
        assert [p["outsideTempC"] for p in api_pts] == [0.0, -3.5, None]
