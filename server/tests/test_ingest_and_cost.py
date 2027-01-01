from __future__ import annotations

import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "server"))

from app.config import load_config  # noqa: E402
from app.cost import apply_charge_cost, compute_weighted_energy_price  # noqa: E402
from app.db import Database  # noqa: E402
from app.telemetry import (  # noqa: E402
    reconcile_fragmented_sessions,
    build_charge_comparison,
    build_health_report,
    export_charge_csv,
    export_trip_csv,
    export_trip_gpx,
    get_charge_detail,
    get_trip_detail,
    ingest_batch,
)

VIN = "LSJWH409XPN123456"


def _make_db(tmp_path: Path):
    cfg = load_config(
        {
            "data_dir": str(tmp_path),
            "admin_password": "secret",
            "ac_price_try": 2.50,
            "dc_price_try": 10.00,
            "disable_background": True,
        }
    )
    db = Database(cfg.db_path, cfg.backup_dir)
    return db, cfg


def test_1hz_charge_trip_segmentation_and_dynamic_cost(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        base_ms = 1_760_000_000_000.0
        # 1) DC charge: 60 minutes at ~40 kW -> ~40 kWh, SoC 20% -> 80%
        charge_pts = []
        for i in range(61):
            soc = 20.0 + i
            kw = 60.0 if soc < 50 else 20.0
            charge_pts.append(
                {
                    "ts": base_ms + i * 60_000.0,
                    "charging": 1,
                    "isDc": 1,
                    "soc": soc,
                    "powerKw": kw,
                    "battTempC": 22.0 + i * 0.2,
                    "outsideTempC": 14.0,
                    "sohPct": 96.4,
                    "voltageV": 400.0,
                    "currentA": kw * 1000 / 400.0,
                }
            )
        # 2) Drive trip 20 min later: 10 km, 2.0 kWh consumed, 0.4 kWh regen -> 1.6 kWh net
        trip_base = base_ms + 90 * 60_000.0
        trip_pts = []
        for i in range(11):
            trip_pts.append(
                {
                    "ts": trip_base + i * 60_000.0,
                    "charging": 0,
                    "lat": 41.0082 + i * 0.005,
                    "lon": 28.9784 + i * 0.004,
                    "altitudeM": 10.0 + i * 8.0,
                    "speedKmh": 60.0,
                    "powerKw": -5.0 if i == 5 else 15.0,
                    "soc": 80.0 - i * 0.5,
                    "odometerKm": 1000.0 + i * 1.0,
                    "consumedKwh": i * 0.2,
                    "regenKwh": i * 0.04,
                    "outsideTempC": 15.0,
                    "battTempC": 28.0,
                    "sohPct": 96.4,
                    "tyreFlBar": 2.45,
                    "tyreFrBar": 2.44,
                    "tyreRlBar": 2.40,
                    "tyreRrBar": 2.41,
                    "tyreFlTempC": 26.0,
                    "tyreFrTempC": 26.0,
                    "tyreRlTempC": 24.0,
                    "tyreRrTempC": 24.0,
                }
            )

        res = ingest_batch(db, cfg, {"vin": VIN, "points": charge_pts + trip_pts})
        assert res["ok"] is True
        assert res["ingestedPoints"] == 72
        assert res["chargesUpdated"] == 1
        assert res["tripsUpdated"] == 1

        charges = db.query_all("SELECT * FROM charges WHERE vin = ?", (VIN,))
        trips = db.query_all("SELECT * FROM trips WHERE vin = ?", (VIN,))
        assert len(charges) == 1
        assert len(trips) == 1
        chg = charges[0]
        trp = trips[0]
        assert chg["is_dc"] == 1
        assert chg["energy_kwh"] > 35.0
        assert trp["distance_km"] == 10.0
        assert trp["consumed_kwh"] == 2.0
        assert trp["regen_kwh"] == 0.4
        assert trp["net_kwh"] == 1.6
        assert trp["ascent_m"] == 80.0

        # Unified 1-minute samples emitted for iOS /api/mobile/sync
        samples = db.list_samples_since(None, limit=200)
        assert len(samples) == 72
        assert samples[-1]["source"] == "mg4control"

        # Default DC price was 10.00 TL/kWh; override charge cost to 5.00 TL/kWh equivalent
        energy = float(chg["energy_kwh"])
        updated = apply_charge_cost(db, cfg, str(chg["id"]), cost_try=round(energy * 5.0, 2))
        assert updated is not None
        assert updated["cost_override"] == 1
        assert abs(compute_weighted_energy_price(db, cfg, VIN) - 5.0) < 0.01

        trp_after = db.query_one("SELECT cost_try, cost_source FROM trips WHERE id = ?", (str(trp["id"]),))
        assert trp_after["cost_source"] == "weighted_avg"
        assert abs(float(trp_after["cost_try"]) - 8.0) < 0.05  # 1.6 kWh * 5.0 TL

        # Detail & exports
        chg_detail = get_charge_detail(db, str(chg["id"]))
        assert chg_detail and len(chg_detail["points"]) == 61
        trp_detail = get_trip_detail(db, str(trp["id"]))
        assert trp_detail and len(trp_detail["points"]) == 11

        csv_chg = export_charge_csv(db, str(chg["id"]))
        assert csv_chg and "power_kw" in csv_chg
        csv_trp = export_trip_csv(db, str(trp["id"]))
        assert csv_trp and "altitude_m" in csv_trp
        gpx = export_trip_gpx(db, str(trp["id"]))
        assert gpx and "<gpx" in gpx and "<trkpt" in gpx

        health = build_health_report(db, cfg, VIN)
        assert health["latestSohPct"] == 96.4
        assert health["tyres"]["fl"]["bar"] == 2.45
        assert len(health["monthly"]) == 1
    finally:
        db.close()


def test_history_dedupe_and_charge_comparison(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t0 = 1_760_100_000.0  # seconds input -> should normalize to ms!
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {"ts": t0, "charging": 1, "isDc": 0, "soc": 30, "powerKw": 11.0},
                    {"ts": t0 + 60, "charging": 1, "isDc": 0, "soc": 40, "powerKw": 10.5},
                ],
                "charges": [
                    {"startTs": t0 + 15, "endTs": t0 + 120, "isDc": 0, "energyKwh": 12.0, "costTry": 36.0},
                ],
            },
        )
        # Historical summary within ±60s should dedupe onto same charge row
        rows = db.query_all("SELECT id, start_ts FROM charges WHERE vin = ?", (VIN,))
        assert len(rows) == 1
        assert rows[0]["start_ts"] > 1e12  # normalized to ms

        # Second charge session 2 hours later for comparison
        t2 = t0 + 7200
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {"ts": t2, "charging": 1, "isDc": 1, "soc": 30, "powerKw": 80.0},
                    {"ts": t2 + 60, "charging": 1, "isDc": 1, "soc": 40, "powerKw": 75.0},
                ],
            },
        )
        all_charges = db.query_all("SELECT id FROM charges WHERE vin = ? ORDER BY start_ts ASC", (VIN,))
        assert len(all_charges) == 2
        comp = build_charge_comparison(db, str(all_charges[0]["id"]), str(all_charges[1]["id"]))
        assert comp["a"] and comp["b"]
        assert len(comp["a"]["bins"]) == 2
        assert len(comp["b"]["bins"]) == 2
    finally:
        db.close()


def test_backup_rotation(tmp_path: Path) -> None:
    db, _ = _make_db(tmp_path)
    try:
        db.upsert_vehicle({"vin": VIN, "name": "MG4 Test"})
        p1 = db.create_backup(retain_count=2)
        assert p1.exists()
        assert len(db.list_backups()) == 1
        # Fake older backup file to confirm retention cleanup
        old = db.backup_dir / "mgtakip-20200101-000000.sqlite.gz"
        old.write_bytes(b"old")
        old2 = db.backup_dir / "mgtakip-20200102-000000.sqlite.gz"
        old2.write_bytes(b"old2")
        time.sleep(0.01)
        db.create_backup(retain_count=2)
        assert len(db.list_backups()) == 2
        assert not old.exists()
    finally:
        db.close()


def test_ac_sleep_gap_merge_and_energy_fallback(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t0 = 1_760_200_000_000.0
        pts = [
            {"ts": t0, "charging": 1, "isDc": 0, "soc": 30.0, "powerKw": 0.0, "odometerKm": 500.0, "lat": 41.0, "lon": 29.0},
            {"ts": t0 + 25 * 60_000.0, "charging": 1, "isDc": 0, "soc": 35.0, "powerKw": 0.0, "odometerKm": 500.0, "lat": 41.0, "lon": 29.0},
            {"ts": t0 + 85 * 60_000.0, "charging": 1, "isDc": 0, "soc": 45.0, "powerKw": 0.0, "odometerKm": 500.0, "lat": 41.0, "lon": 29.0},
        ]
        res = ingest_batch(db, cfg, {"vin": VIN, "points": pts})
        assert res["ok"] is True
        charges = db.query_all("SELECT * FROM charges WHERE vin = ?", (VIN,))
        assert len(charges) == 1
        assert charges[0]["start_soc"] == 30.0
        assert charges[0]["end_soc"] == 45.0
        # Delta-SoC fallback (15% of 61.7 kWh = ~9.26 kWh) kicks in when powerKw is 0
        assert float(charges[0]["energy_kwh"]) > 8.5
    finally:
        db.close()


def test_reconcile_fragmented_charges_and_trips_is_idempotent(tmp_path: Path) -> None:
    from app.telemetry import reconcile_fragmented_sessions

    db, cfg = _make_db(tmp_path)
    try:
        t0 = 1_760_300_000_000.0
        now = time.time() * 1000.0
        with db.transaction() as conn:
            conn.execute(
                "INSERT INTO charges (id, vin, source, start_ts, end_ts, is_dc, start_soc, end_soc, energy_kwh, duration_s, lat, lon, point_count, updated_at) VALUES (?, ?, 'mg4control', ?, ?, 0, 40, 45, 0.0, 120, 41.0, 29.0, 2, ?)",
                ("chg_1", VIN, t0, t0 + 2 * 60_000.0, now),
            )
            conn.execute(
                "INSERT INTO charges (id, vin, source, start_ts, end_ts, is_dc, start_soc, end_soc, energy_kwh, duration_s, lat, lon, point_count, updated_at) VALUES (?, ?, 'mg4control', ?, ?, 0, 45, 55, 0.0, 120, 41.0, 29.0, 2, ?)",
                ("chg_2", VIN, t0 + 30 * 60_000.0, t0 + 32 * 60_000.0, now),
            )
            conn.execute("INSERT INTO telemetry_1hz (vin, ts, charge_id, charging, is_dc, soc, power_kw, lat, lon) VALUES (?, ?, 'chg_1', 1, 0, 40, 7.0, 41.0, 29.0)", (VIN, t0))
            conn.execute("INSERT INTO telemetry_1hz (vin, ts, charge_id, charging, is_dc, soc, power_kw, lat, lon) VALUES (?, ?, 'chg_2', 1, 0, 55, 7.0, 41.0, 29.0)", (VIN, t0 + 32 * 60_000.0))

            t_trip = t0 + 5 * 3_600_000.0
            conn.execute(
                "INSERT INTO trips (id, vin, source, start_ts, end_ts, distance_km, duration_s, start_soc, end_soc, consumed_kwh, regen_kwh, net_kwh, end_lat, end_lon, point_count, updated_at) VALUES (?, ?, 'mg4control', ?, ?, 3.0, 300, 80, 78, 0.6, 0.1, 0.5, 41.01, 29.01, 2, ?)",
                ("trp_1", VIN, t_trip, t_trip + 5 * 60_000.0, now),
            )
            conn.execute(
                "INSERT INTO trips (id, vin, source, start_ts, end_ts, distance_km, duration_s, start_soc, end_soc, consumed_kwh, regen_kwh, net_kwh, start_lat, start_lon, point_count, updated_at) VALUES (?, ?, 'mg4control', ?, ?, 4.0, 300, 78, 76, 0.8, 0.1, 0.7, 41.0101, 29.0101, 2, ?)",
                ("trp_2", VIN, t_trip + 6 * 60_000.0, t_trip + 11 * 60_000.0, now),
            )
            conn.execute("INSERT INTO telemetry_1hz (vin, ts, trip_id, charging, speed_kmh, odometer_km, soc, lat, lon) VALUES (?, ?, 'trp_1', 0, 40, 100.0, 80, 41.01, 29.01)", (VIN, t_trip))
            conn.execute("INSERT INTO telemetry_1hz (vin, ts, trip_id, charging, speed_kmh, odometer_km, soc, lat, lon) VALUES (?, ?, 'trp_2', 0, 45, 107.0, 76, 41.0101, 29.0101)", (VIN, t_trip + 11 * 60_000.0))

        first = reconcile_fragmented_sessions(db, cfg)
        assert first["mergedCharges"] == 1
        assert first["mergedTrips"] == 1
        assert len(db.query_all("SELECT id FROM charges WHERE vin = ?", (VIN,))) == 1
        assert len(db.query_all("SELECT id FROM trips WHERE vin = ?", (VIN,))) == 1

        second = reconcile_fragmented_sessions(db, cfg)
        assert second["mergedCharges"] == 0
        assert second["mergedTrips"] == 0
    finally:
        db.close()


def test_ready_session_continuity_and_history_dedupe_and_rich_sample(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t0 = 1_760_400_000_000.0
        pts = [
            {
                "ts": t0,
                "charging": 0,
                "ready": 1,
                "readySessionId": "rdy_alpha",
                "speedKmh": 30.0,
                "odometerKm": 200.0,
                "soc": 70.0,
                "battTempC": 21.5,
                "sohPct": 97.2,
                "tyreFlTempC": 24.0,
                "driveMode": "ECO",
                "regenLevel": "HIGH",
                "hvacSetpointC": 22.0,
            },
            # Stopped at traffic light for 10 min under same READY session -> stays ONE trip
            {"ts": t0 + 10 * 60_000.0, "charging": 0, "ready": 1, "readySessionId": "rdy_alpha", "speedKmh": 0.0, "odometerKm": 202.0, "soc": 69.0},
            # Explicit ready=0 boundary marker
            {"ts": t0 + 11 * 60_000.0, "charging": 0, "ready": 0, "speedKmh": 0.0, "odometerKm": 202.0, "soc": 69.0},
            # New READY session right after -> SECOND trip
            {"ts": t0 + 12 * 60_000.0, "charging": 0, "ready": 1, "readySessionId": "rdy_beta", "speedKmh": 25.0, "odometerKm": 202.0, "soc": 69.0},
            {"ts": t0 + 14 * 60_000.0, "charging": 0, "ready": 1, "readySessionId": "rdy_beta", "speedKmh": 0.0, "odometerKm": 204.0, "soc": 68.0},
        ]
        # Include an overlapping historical trip summary covering rdy_alpha window
        history_trip = {
            "startTs": t0 + 3 * 60_000.0,
            "endTs": t0 + 8 * 60_000.0,
            "distanceKm": 1.8,
            "netKwh": 0.4,
            "costTry": 1.2,
        }
        ingest_batch(db, cfg, {"vin": VIN, "points": pts, "trips": [history_trip]})

        trips = db.query_all("SELECT id, source, cost_try FROM trips WHERE vin = ? ORDER BY start_ts ASC", (VIN,))
        assert len(trips) == 2
        assert trips[0]["source"] == "mg4control"
        assert float(trips[0]["cost_try"]) == 1.2

        samples = db.list_samples_since(None, limit=50)
        rich = next(s for s in samples if s.get("battTempC") is not None)
        assert rich["battTempC"] == 21.5
        assert rich["sohPct"] == 97.2
        assert rich["tyreFlTempC"] == 24.0
        assert rich["driveMode"] == "ECO"
        assert rich["regenLevel"] == "HIGH"
        assert rich["hvacSetpointC"] == 22.0
    finally:
        db.close()


def test_legacy_1hz_continuous_stream_stays_single_trip(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t0 = 1_760_500_000_000.0
        pts = [
            {"ts": t0, "charging": 0, "speedKmh": 20.0, "odometerKm": 300.0, "soc": 60.0},
            {"ts": t0 + 1_000.0, "charging": 0, "speedKmh": 0.0, "odometerKm": 300.0, "soc": 60.0},
            {"ts": t0 + 2_000.0, "charging": 0, "speedKmh": 0.0, "odometerKm": 300.0, "soc": 60.0},
            {"ts": t0 + 3_000.0, "charging": 0, "speedKmh": 18.0, "odometerKm": 300.5, "soc": 59.9},
        ]
        ingest_batch(db, cfg, {"vin": VIN, "points": pts})
        trips = db.query_all("SELECT id FROM trips WHERE vin = ?", (VIN,))
        assert len(trips) == 1
    finally:
        db.close()


def test_vhal_placeholder_tyres_filtered_on_ingest_and_sanitized_on_startup(tmp_path: Path) -> None:
    import json
    from app.telemetry import build_health_report, sanitize_vhal_placeholder_tyres

    db, cfg = _make_db(tmp_path)
    try:
        t0 = 1_760_600_000_000.0
        # 1. Real driving reading followed by parked VHAL boot placeholder (2.20 bar / 30°C on all 4)
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {
                        "ts": t0,
                        "speedKmh": 0.0,
                        "soc": 70.0,
                        "tyreFlBar": 2.56,
                        "tyreFrBar": 2.56,
                        "tyreRlBar": 2.56,
                        "tyreRrBar": 2.56,
                        "tyreFlTempC": 18.0,
                        "tyreFrTempC": 16.0,
                        "tyreRlTempC": 18.0,
                        "tyreRrTempC": 18.0,
                    },
                    {
                        "ts": t0 + 120_000.0,
                        "speedKmh": 0.0,
                        "soc": 70.0,
                        "tyreFlBar": 2.200000047683716,
                        "tyreFrBar": 2.200000047683716,
                        "tyreRlBar": 2.200000047683716,
                        "tyreRrBar": 2.200000047683716,
                        "tyreFlTempC": 30.0,
                        "tyreFrTempC": 30.0,
                        "tyreRlTempC": 30.0,
                        "tyreRrTempC": 30.0,
                    },
                ],
            },
        )
        health = build_health_report(db, cfg, VIN)
        assert health["tyres"] is not None
        assert health["tyres"]["fl"]["tempC"] == 18.0
        assert health["tyres"]["fr"]["tempC"] == 16.0
        assert abs(health["tyres"]["fl"]["bar"] - 2.56) < 1e-3

        latest_sample = db.latest_sample(VIN)
        assert latest_sample is not None
        assert latest_sample["tyreFlTempC"] is None
        assert latest_sample["tyreFlBar"] is None

        # 2. Moving car in summer with 2.20 bar / 30°C must be KEPT
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {
                        "ts": t0 + 240_000.0,
                        "speedKmh": 60.0,
                        "soc": 69.0,
                        "tyreFlBar": 2.20,
                        "tyreFrBar": 2.20,
                        "tyreRlBar": 2.20,
                        "tyreRrBar": 2.20,
                        "tyreFlTempC": 30.0,
                        "tyreFrTempC": 30.0,
                        "tyreRlTempC": 30.0,
                        "tyreRrTempC": 30.0,
                    }
                ],
            },
        )
        assert build_health_report(db, cfg, VIN)["tyres"]["fl"]["tempC"] == 30.0

        # 3. Parked car with genuine non-default pressure (2.52 bar / 30°C) must be KEPT
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {
                        "ts": t0 + 360_000.0,
                        "speedKmh": 0.0,
                        "soc": 69.0,
                        "tyreFlBar": 2.52,
                        "tyreFrBar": 2.52,
                        "tyreRlBar": 2.52,
                        "tyreRrBar": 2.52,
                        "tyreFlTempC": 30.0,
                        "tyreFrTempC": 30.0,
                        "tyreRlTempC": 30.0,
                        "tyreRrTempC": 30.0,
                    }
                ],
            },
        )
        health_hot = build_health_report(db, cfg, VIN)
        assert abs(health_hot["tyres"]["fl"]["bar"] - 2.52) < 1e-3
        assert health_hot["tyres"]["fl"]["tempC"] == 30.0

        # 4. Partial-null boot pressure row ([None, 2.2, 2.2, 2.2] + 30°C) must also be filtered on ingest
        t_partial = t0 + 420_000.0
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {
                        "ts": t_partial,
                        "speedKmh": 0.0,
                        "soc": 69.0,
                        "tyreFlBar": None,
                        "tyreFrBar": 2.20,
                        "tyreRlBar": 2.20,
                        "tyreRrBar": 2.20,
                        "tyreFlTempC": 30.0,
                        "tyreFrTempC": 30.0,
                        "tyreRlTempC": 30.0,
                        "tyreRrTempC": 30.0,
                    }
                ],
            },
        )
        partial_sample = db.latest_sample(VIN)
        assert partial_sample is not None
        assert partial_sample["tyreFrBar"] is None
        assert partial_sample["tyreFlTempC"] is None
        assert abs(build_health_report(db, cfg, VIN)["tyres"]["fl"]["bar"] - 2.52) < 1e-3

        # 5. Pre-existing polluted telemetry_1hz + samples rows (full & partial-null) are sanitized idempotently
        t_bogus = t0 + 480_000.0
        t_bogus_partial = t0 + 540_000.0
        with db.transaction() as conn:
            conn.execute(
                """
                INSERT INTO telemetry_1hz (
                  vin, ts, speed_kmh, soc,
                  tyre_fl_bar, tyre_fr_bar, tyre_rl_bar, tyre_rr_bar,
                  tyre_fl_temp_c, tyre_fr_temp_c, tyre_rl_temp_c, tyre_rr_temp_c
                ) VALUES (?, ?, 0.0, 68.0, 2.20, 2.20, 2.20, 2.20, 30.0, 30.0, 30.0, 30.0)
                """,
                (VIN, t_bogus),
            )
            conn.execute(
                """
                INSERT INTO telemetry_1hz (
                  vin, ts, speed_kmh, soc,
                  tyre_fl_bar, tyre_fr_bar, tyre_rl_bar, tyre_rr_bar,
                  tyre_fl_temp_c, tyre_fr_temp_c, tyre_rl_temp_c, tyre_rr_temp_c
                ) VALUES (?, ?, 0.0, 68.0, NULL, 2.20, 2.20, 2.20, 30.0, 30.0, 30.0, 30.0)
                """,
                (VIN, t_bogus_partial),
            )
            conn.execute(
                "INSERT INTO samples (vin, ts, source, json) VALUES (?, ?, 'mg4control', ?)",
                (
                    VIN,
                    t_bogus,
                    json.dumps(
                        {
                            "vin": VIN,
                            "ts": t_bogus,
                            "source": "mg4control",
                            "speedKmh": 0.0,
                            "tyreFlBar": 2.20,
                            "tyreFrBar": 2.20,
                            "tyreRlBar": 2.20,
                            "tyreRrBar": 2.20,
                            "tyreFlTempC": 30.0,
                            "tyreFrTempC": 30.0,
                            "tyreRlTempC": 30.0,
                            "tyreRrTempC": 30.0,
                        }
                    ),
                ),
            )
            conn.execute(
                "INSERT INTO samples (vin, ts, source, json) VALUES (?, ?, 'mg4control', ?)",
                (
                    VIN,
                    t_bogus_partial,
                    json.dumps(
                        {
                            "vin": VIN,
                            "ts": t_bogus_partial,
                            "source": "mg4control",
                            "speedKmh": 0.0,
                            "tyreFlBar": None,
                            "tyreFrBar": 2.20,
                            "tyreRlBar": 2.20,
                            "tyreRrBar": 2.20,
                            "tyreFlTempC": 30.0,
                            "tyreFrTempC": 30.0,
                            "tyreRlTempC": 30.0,
                            "tyreRrTempC": 30.0,
                        }
                    ),
                ),
            )

        res1 = sanitize_vhal_placeholder_tyres(db)
        assert res1 == {"sanitizedTyreRows": 2, "sanitizedTyreSamples": 2}

        restored = build_health_report(db, cfg, VIN)
        assert abs(restored["tyres"]["fl"]["bar"] - 2.52) < 1e-3

        bogus_sample = db.latest_sample(VIN)
        assert bogus_sample is not None
        assert bogus_sample["tyreFrBar"] is None
        assert bogus_sample["tyreFlTempC"] is None

        res2 = sanitize_vhal_placeholder_tyres(db)
        assert res2 == {"sanitizedTyreRows": 0, "sanitizedTyreSamples": 0}
    finally:
        db.close()




def test_revision_pages_include_late_and_replaced_points(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t = 1_800_000_000_000
        db.upsert_sample({"vin": VIN, "ts": t, "soc": 80})
        _, cursor, _ = db.sync_page(None, 1)
        db.upsert_sample({"vin": VIN, "ts": t - 60000, "soc": 81})
        db.upsert_sample({"vin": VIN, "ts": t, "soc": 79})
        page, cursor, more = db.sync_page(cursor, 1)
        assert more and page[0]["soc"] == 81
        page, cursor, more = db.sync_page(cursor, 1)
        assert not more and page[0]["soc"] == 79
        assert db.sync_page(cursor, 1) == ([], cursor, False)
    finally:
        db.close()


def test_ready_id_change_without_exit_marker(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t = 1_800_000_000_000
        ingest_batch(db, cfg, {"vin": VIN, "points": [
            {"ts": t + i * 60000, "ready": 1, "readySessionId": sid}
            for i, sid in enumerate(["A", "A", "B", "B"])
        ]})
        reconcile_fragmented_sessions(db, cfg)
        assert len(db.query_all("SELECT id FROM trips")) == 2
    finally:
        db.close()


def test_history_cannot_replace_invoice_or_raw_summary(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t = 1_800_000_000_000
        ingest_batch(db, cfg, {"vin": VIN, "points": [
            {"ts": t + i * 60000, "charging": 1, "powerKw": 7} for i in range(5)
        ]})
        cid = db.query_one("SELECT id FROM charges")["id"]
        apply_charge_cost(db, cfg, cid, cost_try=99)
        ingest_batch(db, cfg, {"vin": VIN, "charges": [
            {"startTs": t, "endTs": t + 240000, "energyKwh": 7, "costTry": 28}
        ]})
        assert tuple(db.query_one("SELECT cost_try, point_count, peak_kw FROM charges")) == (99, 5, 7)
    finally:
        db.close()


def test_free_charge_and_future_charge_price(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t = 1_800_000_000_000
        ingest_batch(db, cfg, {"vin": VIN, "charges": [
            {"startTs": t, "endTs": t + 60000, "energyKwh": 7, "costTry": 28}
        ], "trips": [{"startTs": t + 120000, "netKwh": 10}]})
        ingest_batch(db, cfg, {"vin": VIN, "charges": [
            {"startTs": t + 3600000, "energyKwh": 7, "costTry": 84}
        ]})
        assert db.query_one("SELECT cost_try FROM trips")[0] == 40
        assert compute_weighted_energy_price(db, cfg, VIN) == 8
        cid = db.query_one("SELECT id FROM charges ORDER BY start_ts DESC")[0]
        apply_charge_cost(db, cfg, cid, cost_try=0)
        assert compute_weighted_energy_price(db, cfg, VIN) == 2
        assert db.query_one("SELECT cost_try FROM trips")[0] == 40
    finally:
        db.close()


def test_sleep_gap_does_not_imply_full_power(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path)
    try:
        t = 1_800_000_000_000
        ingest_batch(db, cfg, {"vin": VIN, "points": [
            {"ts": t, "charging": 1, "powerKw": 7, "soc": 50},
            {"ts": t + 5400000, "charging": 1, "powerKw": 7, "soc": 52},
        ]})
        assert db.query_one("SELECT energy_kwh FROM charges")[0] == 1.234
    finally:
        db.close()


def test_minute_merge_late_packets_and_independent_times(tmp_path):
    db, cfg = _make_db(tmp_path)
    try:
        t = 1800000000000
        db.upsert_sample(dict(vin=VIN, ts=t+10000, source="live", locked=1))
        for offset, values in [(1000, {"tyreFlBar": 2.5}), (15000, {"soc": 63}),
                               (45000, {"soc": 62}), (30000, {"soc": 63, "tyreFrBar": 2.3})]:
            ingest_batch(db, cfg, dict(vin=VIN, points=[dict(ts=t+offset, ready=0, **values)]))
        assert len(db.list_samples_since()) == 2
        assert db.query_one("SELECT count(*) FROM telemetry_1hz")[0] == 4
        s = db.latest_sample(VIN)
        assert s["soc"] == 62 and s["tyreFlBar"] == 2.5 and s["tyreFrBar"] == 2.3
        assert s["sensorTs"]["tyreFlBar"] == t+1000
        assert s["sensorTs"]["tyreFrBar"] == t+30000
        assert s["sensorTs"]["soc"] == t+45000
    finally:
        db.close()


def test_rollup_equivalence_across_batches_and_replays(tmp_path):
    for charge in (False, True):
        table = "charges" if charge else "trips"
        db, cfg = _make_db(tmp_path / table)
        t = 1800000000000
        points = [dict(ts=t+i*1000, speedKmh=45, ready=int(not charge), charging=int(charge),
                       powerKw=7 if charge or i%5 else -2, soc=70+i/100,
                       lat=41+i/100000, lon=29, altitudeM=30+i%20, battTempC=20+i/10)
                  for i in range(120)]
        def summary():
            data = dict(db.query_one("SELECT * FROM " + table))
            data.pop("updated_at")
            return data
        try:
            for start in range(0,120,15):
                ingest_batch(db, cfg, {"vin": VIN, "points": points[start:start+15]})
            calculated = summary()
            assert calculated["point_count"] == 120
            ingest_batch(db, cfg, {"vin": VIN, "points": points})
            assert summary() == calculated
            points[14]["powerKw"] = 18
            ingest_batch(db, cfg, {"vin": VIN, "points": [points[14]]})
            assert summary() != calculated
            corrected = summary()
            ingest_batch(db, cfg, {"vin": VIN, "points": points})
            assert summary() == corrected
        finally:
            db.close()


def test_sanitize_mislabelled_batt_temp_is_one_time_and_preserves_post_migration(tmp_path: Path) -> None:
    import json
    from app.telemetry import sanitize_mislabelled_batt_temp

    db, cfg = _make_db(tmp_path / "batt_temp_san")
    try:
        base_ts = 1_800_000_000_000.0
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [
                    {"ts": base_ts, "charging": 1, "soc": 50.0, "powerKw": -7.0, "battTempC": 5.6, "outsideTempC": 20.0},
                    {"ts": base_ts + 60_000.0, "charging": 1, "soc": 52.0, "powerKw": -7.0, "battTempC": 0.0, "outsideTempC": 20.5},
                    {"ts": base_ts + 3_600_000.0, "ready": 1, "speedKmh": 40.0, "soc": 52.0, "powerKw": 10.0, "battTempC": 0.0},
                ],
            },
        )
        assert db.query_one("SELECT batt_temp_start_c, batt_temp_max_c FROM charges")["batt_temp_start_c"] == 5.6
        assert db.query_one("SELECT batt_temp_avg_c FROM trips")["batt_temp_avg_c"] == 0.0
        rev_before = int(db.query_one("SELECT MAX(revision) AS r FROM samples")["r"])

        res1 = sanitize_mislabelled_batt_temp(db)
        assert res1["telemetryRows"] == 3
        assert res1["charges"] == 1
        assert res1["trips"] == 1
        assert res1["rollups"] >= 1
        assert res1["samples"] >= 1

        assert db.query_one("SELECT COUNT(*) AS c FROM telemetry_1hz WHERE batt_temp_c IS NOT NULL")["c"] == 0
        chg = db.query_one("SELECT batt_temp_start_c, batt_temp_end_c, batt_temp_max_c FROM charges")
        assert chg["batt_temp_start_c"] is None and chg["batt_temp_end_c"] is None and chg["batt_temp_max_c"] is None
        assert db.query_one("SELECT batt_temp_avg_c FROM trips")["batt_temp_avg_c"] is None
        rev_after = int(db.query_one("SELECT MAX(revision) AS r FROM samples")["r"])
        assert rev_after > rev_before
        for srow in db.query_all("SELECT json FROM samples WHERE source = 'mg4control'"):
            p = json.loads(srow["json"])
            assert p.get("battTempC") is None
            assert "battTempC" not in (p.get("sensorTs") or {})
        for rrow in db.query_all("SELECT state FROM session_rollups"):
            st = json.loads(rrow["state"])
            for sec in ("first", "last", "sums", "counts", "maxima"):
                assert "batt_temp_c" not in (st.get(sec) or {})

        # New data ingested after migration marker is NOT wiped by repeated call
        ingest_batch(
            db,
            cfg,
            {
                "vin": VIN,
                "points": [{"ts": base_ts + 7_200_000.0, "charging": 1, "soc": 55.0, "powerKw": -7.0, "battTempC": 21.5}],
            },
        )
        res2 = sanitize_mislabelled_batt_temp(db)
        assert res2 == {"telemetryRows": 0, "charges": 0, "trips": 0, "rollups": 0, "samples": 0}
        assert db.query_one("SELECT batt_temp_c FROM telemetry_1hz WHERE ts = ?", (base_ts + 7_200_000.0,))["batt_temp_c"] == 21.5
    finally:
        db.close()


def test_downsample_lttb_bucket_bounds_and_no_duplicates() -> None:
    from app.telemetry import downsample_lttb

    # Spike in the very first interior bucket (index 2) must be visible and timestamps strictly increasing.
    points = [{"ts": float(i * 1000), "powerKw": 100.0 if i == 2 else float(i % 5)} for i in range(50)]
    out = downsample_lttb(points, "powerKw", threshold=10)
    assert len(out) == 10
    ts_list = [p["ts"] for p in out]
    assert ts_list == sorted(set(ts_list))
    assert out[0]["ts"] == points[0]["ts"]
    assert out[-1]["ts"] == points[-1]["ts"]
    assert any(p["ts"] == 2000.0 for p in out)


def test_get_charge_detail_splices_ismart_sleep_gap_samples(tmp_path: Path) -> None:
    db, cfg = _make_db(tmp_path / "charge_gap")
    try:
        t0 = 1_800_000_000_000.0
        # 1 Hz points at start (t0..t0+60s) and end (t0+60min..t0+61min)
        pts = [
            {"ts": t0, "charging": 1, "isDc": 0, "soc": 46.0, "powerKw": -3.0},
            {"ts": t0 + 60_000.0, "charging": 1, "isDc": 0, "soc": 47.0, "powerKw": -9.5},
            {"ts": t0 + 3_600_000.0, "charging": 1, "isDc": 0, "soc": 76.0, "powerKw": -9.0},
            {"ts": t0 + 3_660_000.0, "charging": 1, "isDc": 0, "soc": 77.0, "powerKw": -8.8},
        ]
        ingest_batch(db, cfg, {"vin": VIN, "points": pts})
        # iSmart samples: one overlapping t0+90s (within 120s -> ignored), two inside sleep gap (kept), one not charging (ignored)
        db.upsert_sample(
            {"vin": VIN, "ts": t0 + 90_000.0, "source": "live", "charging": 1, "soc": 47.5, "chargingPowerKw": 5.0}
        )
        db.upsert_sample(
            {"vin": VIN, "ts": t0 + 1_200_000.0, "source": "live", "charging": 1, "soc": 56.0, "chargingPowerKw": 9.6, "chargingVoltageV": 395.0, "chargingCurrentA": 24.3, "extTempC": 19.0}
        )
        db.upsert_sample(
            {"vin": VIN, "ts": t0 + 2_400_000.0, "source": "live", "charging": 1, "soc": 66.0, "chargingPowerKw": 9.4}
        )
        db.upsert_sample(
            {"vin": VIN, "ts": t0 + 1_800_000.0, "source": "live", "charging": 0, "soc": 61.0, "chargingPowerKw": 9.4}
        )
        chg = db.query_one("SELECT id FROM charges")
        detail = get_charge_detail(db, str(chg["id"]), max_points=360)
        assert detail is not None
        out_ts = [p["ts"] for p in detail["points"]]
        assert out_ts == sorted(out_ts)
        assert t0 + 90_000.0 not in out_ts
        assert t0 + 1_800_000.0 not in out_ts
        assert t0 + 1_200_000.0 in out_ts
        assert t0 + 2_400_000.0 in out_ts
        assert len(detail["points"]) == 6
    finally:
        db.close()

