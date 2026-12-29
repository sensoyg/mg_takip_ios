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
