from __future__ import annotations

import csv
import io
import math
import time
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from typing import Any

from .config import ServerConfig
from .cost import compute_weighted_energy_price, default_charge_unit_price, recalculate_weighted_trips
from .db import Database
from .saic.telemetry import is_valid_coordinate

CHARGE_GAP_MS = 10 * 60_000.0  # matches MG4Control REPRISE_MS (10 min)
TRIP_GAP_MS = 15 * 60_000.0
ELEVATION_THRESHOLD_M = 5.0  # matches MG4Control TripCurve.ELEVATION_THRESHOLD_M
SAMPLE_BUCKET_MS = 60_000.0  # 1-minute unified sample for /api/mobile/sync


def _pick(d: dict[str, Any], *keys: str) -> Any:
    for k in keys:
        if k in d and d[k] is not None:
            return d[k]
    return None


def _opt_float(val: Any) -> float | None:
    if val is None or isinstance(val, bool):
        return None
    try:
        f = float(val)
    except (TypeError, ValueError):
        return None
    return f if math.isfinite(f) else None


def _opt_int(val: Any) -> int | None:
    if val is None:
        return None
    if isinstance(val, bool):
        return 1 if val else 0
    try:
        return int(round(float(val)))
    except (TypeError, ValueError):
        return None


def _normalize_ts_ms(raw: Any) -> float | None:
    f = _opt_float(raw)
    if f is None or f <= 0:
        return None
    return f * 1000.0 if f < 1e12 else f


def _haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(a)))


def _elevation_gain_loss(altitudes: list[float]) -> tuple[float | None, float | None]:
    if len(altitudes) < 2:
        return None, None
    ref = altitudes[0]
    gain = 0.0
    loss = 0.0
    for a in altitudes[1:]:
        diff = a - ref
        if abs(diff) >= ELEVATION_THRESHOLD_M:
            if diff > 0:
                gain += diff
            else:
                loss -= diff
            ref = a
    return round(gain, 1), round(loss, 1)


def normalize_point(raw: dict[str, Any]) -> dict[str, Any] | None:
    ts = _normalize_ts_ms(_pick(raw, "ts", "timestampMs", "timestamp_ms", "utc"))
    if ts is None:
        return None
    lat = _opt_float(_pick(raw, "lat", "latitude"))
    lon = _opt_float(_pick(raw, "lon", "lng", "longitude"))
    if not is_valid_coordinate(lat, lon):
        lat = lon = None
    charging = _opt_int(_pick(raw, "charging", "isCharging", "is_charging"))
    is_dc = _opt_int(_pick(raw, "isDc", "is_dc", "dcfc", "isDcfc"))
    return {
        "ts": ts,
        "lat": lat,
        "lon": lon,
        "heading": _opt_float(_pick(raw, "heading", "bearing")),
        "altitude_m": _opt_float(_pick(raw, "altitudeM", "altitude_m", "elevationM", "elevation")),
        "speed_kmh": _opt_float(_pick(raw, "speedKmh", "speed_kmh", "speed")),
        "power_kw": _opt_float(_pick(raw, "powerKw", "power_kw", "power")),
        "soc": _opt_float(_pick(raw, "soc")),
        "range_km": _opt_float(_pick(raw, "rangeKm", "range_km")),
        "odometer_km": _opt_float(_pick(raw, "odometerKm", "odometer_km", "odometer")),
        "voltage_v": _opt_float(_pick(raw, "voltageV", "voltage_v")),
        "current_a": _opt_float(_pick(raw, "currentA", "current_a")),
        "batt_temp_c": _opt_float(_pick(raw, "battTempC", "batt_temp_c", "batteryTempC")),
        "outside_temp_c": _opt_float(_pick(raw, "outsideTempC", "outside_temp_c", "extTempC")),
        "inside_temp_c": _opt_float(_pick(raw, "insideTempC", "inside_temp_c", "intTempC")),
        "consumed_kwh": _opt_float(_pick(raw, "consumedKwh", "consumed_kwh", "tripConsumedKwh")),
        "regen_kwh": _opt_float(_pick(raw, "regenKwh", "regen_kwh", "tripRegenKwh")),
        "soh_pct": _opt_float(_pick(raw, "sohPct", "soh_pct", "soh")),
        "tyre_fl_bar": _opt_float(_pick(raw, "tyreFlBar", "tyre_fl_bar")),
        "tyre_fr_bar": _opt_float(_pick(raw, "tyreFrBar", "tyre_fr_bar")),
        "tyre_rl_bar": _opt_float(_pick(raw, "tyreRlBar", "tyre_rl_bar")),
        "tyre_rr_bar": _opt_float(_pick(raw, "tyreRrBar", "tyre_rr_bar")),
        "tyre_fl_temp_c": _opt_float(_pick(raw, "tyreFlTempC", "tyre_fl_temp_c")),
        "tyre_fr_temp_c": _opt_float(_pick(raw, "tyreFrTempC", "tyre_fr_temp_c")),
        "tyre_rl_temp_c": _opt_float(_pick(raw, "tyreRlTempC", "tyre_rl_temp_c")),
        "tyre_rr_temp_c": _opt_float(_pick(raw, "tyreRrTempC", "tyre_rr_temp_c")),
        "charging": charging,
        "is_dc": is_dc,
        "drive_mode": _pick(raw, "driveMode", "drive_mode"),
        "regen_level": _pick(raw, "regenLevel", "regen_level"),
        "hvac_setpoint_c": _opt_float(_pick(raw, "hvacSetpointC", "hvac_setpoint_c")),
    }


def _recompute_charge_summary(conn: Any, db: Database, cfg: ServerConfig, charge_id: str, vin: str) -> None:
    rows = conn.execute(
        """
        SELECT ts, lat, lon, soc, power_kw, batt_temp_c, outside_temp_c, soh_pct, is_dc, consumed_kwh
        FROM telemetry_1hz
        WHERE charge_id = ?
        ORDER BY ts ASC
        """,
        (charge_id,),
    ).fetchall()
    if not rows:
        return
    start_ts = float(rows[0]["ts"])
    end_ts = float(rows[-1]["ts"])
    duration_s = max(1.0, (end_ts - start_ts) / 1000.0)
    socs = [float(r["soc"]) for r in rows if r["soc"] is not None]
    powers = [abs(float(r["power_kw"])) for r in rows if r["power_kw"] is not None and abs(float(r["power_kw"])) > 0.05]
    btemps = [float(r["batt_temp_c"]) for r in rows if r["batt_temp_c"] is not None]
    otemps = [float(r["outside_temp_c"]) for r in rows if r["outside_temp_c"] is not None]
    sohs = [float(r["soh_pct"]) for r in rows if r["soh_pct"] is not None]
    is_dc = 1 if any(int(r["is_dc"] or 0) == 1 for r in rows) or (powers and max(powers) > 22.0) else 0

    # Trapezoidal integration of kW over dt (hours) for accurate charge energy
    energy_kwh = 0.0
    if len(rows) >= 2:
        for prev, curr in zip(rows, rows[1:]):
            dt_h = (float(curr["ts"]) - float(prev["ts"])) / 3_600_000.0
            if 0 < dt_h <= 0.25:
                p0 = abs(float(prev["power_kw"])) if prev["power_kw"] is not None else 0.0
                p1 = abs(float(curr["power_kw"])) if curr["power_kw"] is not None else 0.0
                energy_kwh += ((p0 + p1) / 2.0) * dt_h
    energy_kwh = round(energy_kwh, 3)

    lat = next((float(r["lat"]) for r in rows if r["lat"] is not None), None)
    lon = next((float(r["lon"]) for r in rows if r["lon"] is not None), None)

    existing = conn.execute("SELECT cost_override, cost_try, unit_price_try, currency FROM charges WHERE id = ?", (charge_id,)).fetchone()
    cost_override = int(existing["cost_override"]) if existing else 0
    if cost_override and existing:
        cost_try = existing["cost_try"]
        unit_price = existing["unit_price_try"]
        currency = existing["currency"] or "TRY"
    else:
        unit_price = default_charge_unit_price(db, cfg, bool(is_dc))
        cost_try = round(energy_kwh * unit_price, 2) if energy_kwh > 0 else 0.0
        currency = "TRY"

    conn.execute(
        """
        UPDATE charges
        SET start_ts = ?, end_ts = ?, is_dc = ?, start_soc = ?, end_soc = ?,
            peak_kw = ?, avg_kw = ?, energy_kwh = ?, duration_s = ?,
            lat = COALESCE(?, lat), lon = COALESCE(?, lon),
            batt_temp_start_c = ?, batt_temp_end_c = ?, batt_temp_max_c = ?,
            outside_temp_c = ?, cost_try = ?, unit_price_try = ?, currency = ?,
            soh_pct = ?, point_count = ?, updated_at = ?
        WHERE id = ?
        """,
        (
            start_ts,
            end_ts,
            is_dc,
            socs[0] if socs else None,
            socs[-1] if socs else None,
            round(max(powers), 2) if powers else None,
            round(sum(powers) / len(powers), 2) if powers else None,
            energy_kwh,
            round(duration_s, 1),
            lat,
            lon,
            btemps[0] if btemps else None,
            btemps[-1] if btemps else None,
            max(btemps) if btemps else None,
            round(sum(otemps) / len(otemps), 1) if otemps else None,
            cost_try,
            unit_price,
            currency,
            sohs[-1] if sohs else None,
            len(rows),
            time.time() * 1000.0,
            charge_id,
        ),
    )


def _recompute_trip_summary(conn: Any, db: Database, cfg: ServerConfig, trip_id: str, vin: str) -> None:
    rows = conn.execute(
        """
        SELECT ts, lat, lon, altitude_m, speed_kmh, power_kw, soc, odometer_km,
               consumed_kwh, regen_kwh, outside_temp_c, batt_temp_c, soh_pct
        FROM telemetry_1hz
        WHERE trip_id = ?
        ORDER BY ts ASC
        """,
        (trip_id,),
    ).fetchall()
    if not rows:
        return
    start_ts = float(rows[0]["ts"])
    end_ts = float(rows[-1]["ts"])
    duration_s = max(1.0, (end_ts - start_ts) / 1000.0)
    socs = [float(r["soc"]) for r in rows if r["soc"] is not None]
    speeds = [float(r["speed_kmh"]) for r in rows if r["speed_kmh"] is not None and float(r["speed_kmh"]) >= 0]
    moving_speeds = [s for s in speeds if s > 0.5]
    alts = [float(r["altitude_m"]) for r in rows if r["altitude_m"] is not None]
    ascent_m, descent_m = _elevation_gain_loss(alts)

    odos = [float(r["odometer_km"]) for r in rows if r["odometer_km"] is not None and float(r["odometer_km"]) > 0]
    if len(odos) >= 2 and odos[-1] >= odos[0]:
        distance_km = odos[-1] - odos[0]
    else:
        distance_km = 0.0
        coords = [(float(r["lat"]), float(r["lon"])) for r in rows if r["lat"] is not None and r["lon"] is not None]
        for (la1, lo1), (la2, lo2) in zip(coords, coords[1:]):
            seg = _haversine_km(la1, lo1, la2, lo2)
            if seg < 2.0:
                distance_km += seg
    distance_km = round(distance_km, 3)

    # Prefer cumulative trip counters if present, else integrate 1 Hz power_kw
    consumed_vals = [float(r["consumed_kwh"]) for r in rows if r["consumed_kwh"] is not None]
    regen_vals = [float(r["regen_kwh"]) for r in rows if r["regen_kwh"] is not None]
    if len(consumed_vals) >= 2 and consumed_vals[-1] >= consumed_vals[0] and (consumed_vals[-1] - consumed_vals[0]) > 0.005:
        consumed_kwh = round(consumed_vals[-1] - consumed_vals[0], 3)
        regen_kwh = round(max(0.0, regen_vals[-1] - regen_vals[0]), 3) if len(regen_vals) >= 2 and regen_vals[-1] >= regen_vals[0] else 0.0
    else:
        c_sum = 0.0
        r_sum = 0.0
        for prev, curr in zip(rows, rows[1:]):
            dt_h = (float(curr["ts"]) - float(prev["ts"])) / 3_600_000.0
            if 0 < dt_h <= 0.1 and prev["power_kw"] is not None and curr["power_kw"] is not None:
                avg_p = (float(prev["power_kw"]) + float(curr["power_kw"])) / 2.0
                if avg_p >= 0:
                    c_sum += avg_p * dt_h
                else:
                    r_sum += (-avg_p) * dt_h
        consumed_kwh = round(c_sum, 3)
        regen_kwh = round(r_sum, 3)
    net_kwh = round(max(0.0, consumed_kwh - regen_kwh), 3)
    avg_cons = round((net_kwh / distance_km) * 100.0, 2) if distance_km >= 0.3 and net_kwh > 0 else None

    otemps = [float(r["outside_temp_c"]) for r in rows if r["outside_temp_c"] is not None]
    btemps = [float(r["batt_temp_c"]) for r in rows if r["batt_temp_c"] is not None]
    sohs = [float(r["soh_pct"]) for r in rows if r["soh_pct"] is not None]
    first_coord = next(((float(r["lat"]), float(r["lon"])) for r in rows if r["lat"] is not None and r["lon"] is not None), (None, None))
    last_coord = next(((float(r["lat"]), float(r["lon"])) for r in reversed(rows) if r["lat"] is not None and r["lon"] is not None), (None, None))

    existing = conn.execute("SELECT cost_source, cost_try, unit_price_try FROM trips WHERE id = ?", (trip_id,)).fetchone()
    if existing and existing["cost_source"] in ("mg4control", "manual"):
        cost_try = existing["cost_try"]
        unit_price = existing["unit_price_try"]
        cost_source = str(existing["cost_source"])
    else:
        unit_price = compute_weighted_energy_price(db, cfg, vin)
        cost_try = round(net_kwh * unit_price, 2) if net_kwh > 0 else 0.0
        cost_source = "weighted_avg"

    conn.execute(
        """
        UPDATE trips
        SET start_ts = ?, end_ts = ?, distance_km = ?, duration_s = ?,
            start_soc = ?, end_soc = ?, consumed_kwh = ?, regen_kwh = ?, net_kwh = ?,
            avg_kwh_per_100km = ?, max_speed_kmh = ?, avg_speed_kmh = ?,
            ascent_m = ?, descent_m = ?,
            start_lat = ?, start_lon = ?, end_lat = ?, end_lon = ?,
            cost_try = ?, unit_price_try = ?, cost_source = ?,
            outside_temp_avg_c = ?, batt_temp_avg_c = ?, soh_pct = ?,
            point_count = ?, updated_at = ?
        WHERE id = ?
        """,
        (
            start_ts,
            end_ts,
            distance_km,
            round(duration_s, 1),
            socs[0] if socs else None,
            socs[-1] if socs else None,
            consumed_kwh,
            regen_kwh,
            net_kwh,
            avg_cons,
            round(max(speeds), 1) if speeds else None,
            round(sum(moving_speeds) / len(moving_speeds), 1) if moving_speeds else None,
            ascent_m,
            descent_m,
            first_coord[0],
            first_coord[1],
            last_coord[0],
            last_coord[1],
            cost_try,
            unit_price,
            cost_source,
            round(sum(otemps) / len(otemps), 1) if otemps else None,
            round(sum(btemps) / len(btemps), 1) if btemps else None,
            sohs[-1] if sohs else None,
            len(rows),
            time.time() * 1000.0,
            trip_id,
        ),
    )


def _find_or_create_session(conn: Any, table: str, vin: str, ts: float, gap_ms: float, prefix: str, **extras: Any) -> str:
    row = conn.execute(
        f"""
        SELECT id, end_ts, start_ts
        FROM {table}
        WHERE vin = ? AND start_ts <= ? AND COALESCE(end_ts, start_ts) >= ?
        ORDER BY start_ts DESC LIMIT 1
        """,
        (vin, ts + gap_ms, ts - gap_ms),
    ).fetchone()
    if row:
        sid = str(row["id"])
        cur_start = float(row["start_ts"])
        cur_end = float(row["end_ts"] if row["end_ts"] is not None else cur_start)
        new_start = min(cur_start, ts)
        new_end = max(cur_end, ts)
        if new_start != cur_start or new_end != cur_end:
            conn.execute(
                f"UPDATE {table} SET start_ts = ?, end_ts = ? WHERE id = ?",
                (new_start, new_end, sid),
            )
        return sid
    session_id = f"{prefix}_{vin[-6:]}_{int(ts)}"
    now_ms = time.time() * 1000.0
    if table == "charges":
        conn.execute(
            """
            INSERT OR IGNORE INTO charges (id, vin, source, start_ts, end_ts, is_dc, updated_at)
            VALUES (?, ?, 'mg4control', ?, ?, ?, ?)
            """,
            (session_id, vin, ts, ts, int(extras.get("is_dc") or 0), now_ms),
        )
    else:
        conn.execute(
            """
            INSERT OR IGNORE INTO trips (id, vin, source, start_ts, end_ts, updated_at)
            VALUES (?, ?, 'mg4control', ?, ?, ?)
            """,
            (session_id, vin, ts, ts, now_ms),
        )
    return session_id


def ingest_batch(db: Database, cfg: ServerConfig, payload: dict[str, Any], bound_vin: str | None = None) -> dict[str, Any]:
    raw_vin = str(payload.get("vin") or bound_vin or "").strip().upper()
    if not raw_vin:
        raise ValueError("VIN is required")
    if bound_vin and raw_vin != bound_vin.upper():
        raise ValueError("Device key is restricted to a different VIN")

    if isinstance(payload.get("vehicle"), dict):
        vdata = dict(payload["vehicle"])
        vdata["vin"] = raw_vin
        db.upsert_vehicle(vdata)
    else:
        db.upsert_vehicle({"vin": raw_vin})

    raw_points = payload.get("points") if isinstance(payload.get("points"), list) else []
    points = [p for raw in raw_points if isinstance(raw, dict) and (p := normalize_point(raw)) is not None]
    points.sort(key=lambda p: p["ts"])

    touched_trips: set[str] = set()
    touched_charges: set[str] = set()
    inserted_points = 0
    latest_point: dict[str, Any] | None = None

    with db.transaction() as conn:
        for pt in points:
            ts = pt["ts"]
            charging = pt["charging"] == 1
            moving = (
                not charging
                and (
                    (pt["speed_kmh"] is not None and pt["speed_kmh"] > 0.5)
                    or (pt["power_kw"] is not None and abs(pt["power_kw"]) > 0.5)
                    or bool(pt["drive_mode"])
                )
            )
            trip_id: str | None = None
            charge_id: str | None = None
            if charging:
                charge_id = _find_or_create_session(conn, "charges", raw_vin, ts, CHARGE_GAP_MS, "chg", is_dc=pt["is_dc"])
                touched_charges.add(charge_id)
            elif moving:
                trip_id = _find_or_create_session(conn, "trips", raw_vin, ts, TRIP_GAP_MS, "trp")
                touched_trips.add(trip_id)

            conn.execute(
                """
                INSERT OR REPLACE INTO telemetry_1hz (
                  vin, ts, trip_id, charge_id, lat, lon, heading, altitude_m,
                  speed_kmh, power_kw, soc, range_km, odometer_km, voltage_v, current_a,
                  batt_temp_c, outside_temp_c, inside_temp_c, consumed_kwh, regen_kwh, soh_pct,
                  tyre_fl_bar, tyre_fr_bar, tyre_rl_bar, tyre_rr_bar,
                  tyre_fl_temp_c, tyre_fr_temp_c, tyre_rl_temp_c, tyre_rr_temp_c,
                  charging, is_dc, drive_mode, regen_level, hvac_setpoint_c
                ) VALUES (
                  ?, ?, ?, ?, ?, ?, ?, ?,
                  ?, ?, ?, ?, ?, ?, ?,
                  ?, ?, ?, ?, ?, ?,
                  ?, ?, ?, ?,
                  ?, ?, ?, ?,
                  ?, ?, ?, ?, ?
                )
                """,
                (
                    raw_vin, ts, trip_id, charge_id, pt["lat"], pt["lon"], pt["heading"], pt["altitude_m"],
                    pt["speed_kmh"], pt["power_kw"], pt["soc"], pt["range_km"], pt["odometer_km"], pt["voltage_v"], pt["current_a"],
                    pt["batt_temp_c"], pt["outside_temp_c"], pt["inside_temp_c"], pt["consumed_kwh"], pt["regen_kwh"], pt["soh_pct"],
                    pt["tyre_fl_bar"], pt["tyre_fr_bar"], pt["tyre_rl_bar"], pt["tyre_rr_bar"],
                    pt["tyre_fl_temp_c"], pt["tyre_fr_temp_c"], pt["tyre_rl_temp_c"], pt["tyre_rr_temp_c"],
                    pt["charging"], pt["is_dc"], pt["drive_mode"], pt["regen_level"], pt["hvac_setpoint_c"],
                ),
            )
            inserted_points += 1
            latest_point = pt

        # Merge optional historical finalized charge summaries from MG4Control
        imported_charges = 0
        for raw_c in (payload.get("charges") or []):
            if not isinstance(raw_c, dict):
                continue
            start_ts = _normalize_ts_ms(_pick(raw_c, "startTs", "start_ts"))
            if start_ts is None:
                continue
            end_ts = _normalize_ts_ms(_pick(raw_c, "endTs", "end_ts")) or start_ts
            existing = conn.execute(
                "SELECT id FROM charges WHERE vin = ? AND ABS(start_ts - ?) <= 60000 LIMIT 1",
                (raw_vin, start_ts),
            ).fetchone()
            cid = str(existing["id"]) if existing else f"chg_{raw_vin[-6:]}_{int(start_ts)}"
            is_dc = int(_opt_int(_pick(raw_c, "isDc", "is_dc")) or 0)
            energy_kwh = _opt_float(_pick(raw_c, "energyKwh", "energy_kwh"))
            cost_val = _opt_float(_pick(raw_c, "cost", "costTry", "cost_try"))
            unit_val = _opt_float(_pick(raw_c, "unitPrice", "unitPriceTry", "unit_price_try"))
            has_cost = cost_val is not None and cost_val > 0
            if not has_cost and energy_kwh and energy_kwh > 0:
                unit_val = default_charge_unit_price(db, cfg, bool(is_dc))
                cost_val = round(energy_kwh * unit_val, 2)
            conn.execute(
                """
                INSERT OR REPLACE INTO charges (
                  id, vin, source, start_ts, end_ts, is_dc, start_soc, end_soc,
                  peak_kw, avg_kw, energy_kwh, duration_s, lat, lon,
                  batt_temp_start_c, batt_temp_end_c, batt_temp_max_c, outside_temp_c,
                  cost_try, unit_price_try, cost_override, currency, soh_pct, point_count, updated_at
                ) VALUES (?, ?, 'mg4control_history', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    cid, raw_vin, start_ts, end_ts, is_dc,
                    _opt_float(_pick(raw_c, "startSoc", "start_soc")),
                    _opt_float(_pick(raw_c, "endSoc", "end_soc")),
                    _opt_float(_pick(raw_c, "peakKw", "peak_kw")),
                    _opt_float(_pick(raw_c, "avgKw", "avg_kw")),
                    energy_kwh,
                    _opt_float(_pick(raw_c, "durationS", "duration_s")) or max(1.0, (end_ts - start_ts) / 1000.0),
                    _opt_float(_pick(raw_c, "lat")),
                    _opt_float(_pick(raw_c, "lon")),
                    _opt_float(_pick(raw_c, "battTempStartC", "batt_temp_start_c")),
                    _opt_float(_pick(raw_c, "battTempEndC", "batt_temp_end_c")),
                    _opt_float(_pick(raw_c, "battTempMaxC", "batt_temp_max_c")),
                    _opt_float(_pick(raw_c, "outsideTempC", "outside_temp_c")),
                    cost_val,
                    unit_val,
                    1 if has_cost else 0,
                    str(_pick(raw_c, "currency") or "TRY").upper(),
                    _opt_float(_pick(raw_c, "sohPct", "soh_pct")),
                    int(_opt_int(_pick(raw_c, "pointCount", "point_count")) or 0),
                    time.time() * 1000.0,
                ),
            )
            imported_charges += 1

        # Merge optional historical finalized trip summaries from MG4Control
        imported_trips = 0
        for raw_t in (payload.get("trips") or []):
            if not isinstance(raw_t, dict):
                continue
            start_ts = _normalize_ts_ms(_pick(raw_t, "startTs", "start_ts"))
            if start_ts is None:
                continue
            end_ts = _normalize_ts_ms(_pick(raw_t, "endTs", "end_ts")) or start_ts
            existing = conn.execute(
                "SELECT id FROM trips WHERE vin = ? AND ABS(start_ts - ?) <= 60000 LIMIT 1",
                (raw_vin, start_ts),
            ).fetchone()
            tid = str(existing["id"]) if existing else f"trp_{raw_vin[-6:]}_{int(start_ts)}"
            consumed = _opt_float(_pick(raw_t, "consumedKwh", "consumed_kwh"))
            regen = _opt_float(_pick(raw_t, "regenKwh", "regen_kwh")) or 0.0
            net_kwh = _opt_float(_pick(raw_t, "netKwh", "net_kwh"))
            if net_kwh is None and consumed is not None:
                net_kwh = round(max(0.0, consumed - regen), 3)
            dist = _opt_float(_pick(raw_t, "distanceKm", "distance_km"))
            cost_val = _opt_float(_pick(raw_t, "cost", "costTry", "cost_try"))
            if cost_val is not None and cost_val > 0:
                cost_source = "mg4control"
                unit_val = round(cost_val / net_kwh, 4) if net_kwh and net_kwh > 0 else None
            else:
                unit_val = compute_weighted_energy_price(db, cfg, raw_vin)
                cost_val = round(net_kwh * unit_val, 2) if net_kwh and net_kwh > 0 else None
                cost_source = "weighted_avg"

            conn.execute(
                """
                INSERT OR REPLACE INTO trips (
                  id, vin, source, start_ts, end_ts, distance_km, duration_s,
                  start_soc, end_soc, consumed_kwh, regen_kwh, net_kwh, avg_kwh_per_100km,
                  max_speed_kmh, avg_speed_kmh, ascent_m, descent_m,
                  start_lat, start_lon, end_lat, end_lon,
                  cost_try, unit_price_try, cost_source,
                  outside_temp_avg_c, batt_temp_avg_c, soh_pct, profile_name, point_count, updated_at
                ) VALUES (?, ?, 'mg4control_history', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    tid, raw_vin, start_ts, end_ts, dist,
                    _opt_float(_pick(raw_t, "durationS", "duration_s")) or max(1.0, (end_ts - start_ts) / 1000.0),
                    _opt_float(_pick(raw_t, "startSoc", "start_soc")),
                    _opt_float(_pick(raw_t, "endSoc", "end_soc")),
                    consumed, regen, net_kwh,
                    _opt_float(_pick(raw_t, "avgKwhPer100km", "avg_kwh_per_100km"))
                    or (round((net_kwh / dist) * 100.0, 2) if dist and dist > 0.2 and net_kwh else None),
                    _opt_float(_pick(raw_t, "maxSpeedKmh", "max_speed_kmh")),
                    _opt_float(_pick(raw_t, "avgSpeedKmh", "avg_speed_kmh")),
                    _opt_float(_pick(raw_t, "ascentM", "ascent_m")),
                    _opt_float(_pick(raw_t, "descentM", "descent_m")),
                    _opt_float(_pick(raw_t, "startLat", "start_lat")),
                    _opt_float(_pick(raw_t, "startLon", "start_lon")),
                    _opt_float(_pick(raw_t, "endLat", "end_lat")),
                    _opt_float(_pick(raw_t, "endLon", "end_lon")),
                    cost_val, unit_val, cost_source,
                    _opt_float(_pick(raw_t, "outsideTempAvgC", "outside_temp_avg_c")),
                    _opt_float(_pick(raw_t, "battTempAvgC", "batt_temp_avg_c")),
                    _opt_float(_pick(raw_t, "sohPct", "soh_pct")),
                    _pick(raw_t, "profileName", "profile_name"),
                    int(_opt_int(_pick(raw_t, "pointCount", "point_count")) or 0),
                    time.time() * 1000.0,
                ),
            )
            imported_trips += 1

        for cid in touched_charges:
            _recompute_charge_summary(conn, db, cfg, cid, raw_vin)
        for tid in touched_trips:
            _recompute_trip_summary(conn, db, cfg, tid, raw_vin)

    if touched_charges or imported_charges:
        recalculate_weighted_trips(db, cfg, raw_vin)

    # Emit 1-minute unified MgtSample records into `samples` so /api/mobile/sync sees live MG4Control data
    if latest_point is not None:
        buckets: dict[int, dict[str, Any]] = {}
        for pt in points:
            b = int(pt["ts"] // SAMPLE_BUCKET_MS)
            buckets[b] = pt
        for pt in buckets.values():
            db.upsert_sample(
                {
                    "vin": raw_vin,
                    "ts": pt["ts"],
                    "source": "mg4control",
                    "soc": pt["soc"],
                    "rangeKm": pt["range_km"],
                    "odometerKm": pt["odometer_km"],
                    "extTempC": pt["outside_temp_c"],
                    "intTempC": pt["inside_temp_c"],
                    "tyreFlBar": pt["tyre_fl_bar"],
                    "tyreFrBar": pt["tyre_fr_bar"],
                    "tyreRlBar": pt["tyre_rl_bar"],
                    "tyreRrBar": pt["tyre_rr_bar"],
                    "speedKmh": pt["speed_kmh"],
                    "heading": pt["heading"],
                    "charging": pt["charging"],
                    "chargeCode": 10 if pt["is_dc"] == 1 and pt["charging"] == 1 else (1 if pt["charging"] == 1 else 0),
                    "chargingPowerKw": abs(pt["power_kw"]) if pt["charging"] == 1 and pt["power_kw"] is not None else None,
                    "chargingVoltageV": pt["voltage_v"] if pt["charging"] == 1 else None,
                    "chargingCurrentA": pt["current_a"] if pt["charging"] == 1 else None,
                    "lat": pt["lat"],
                    "lon": pt["lon"],
                }
            )

    return {
        "ok": True,
        "vin": raw_vin,
        "ingestedPoints": inserted_points,
        "tripsUpdated": len(touched_trips) + imported_trips,
        "chargesUpdated": len(touched_charges) + imported_charges,
    }


def downsample_lttb(points: list[dict[str, Any]], value_key: str, threshold: int = 300) -> list[dict[str, Any]]:
    n = len(points)
    if threshold >= n or threshold <= 2:
        return points
    sampled = [points[0]]
    bucket_size = (n - 2) / (threshold - 2)
    a = 0
    for i in range(threshold - 2):
        start = int(math.floor((i + 1) * bucket_size)) + 1
        end = int(math.floor((i + 2) * bucket_size)) + 1
        end = min(end, n)
        avg_start = end
        avg_end = min(int(math.floor((i + 3) * bucket_size)) + 1, n)
        avg_x = avg_y = 0.0
        avg_len = max(1, avg_end - avg_start)
        for j in range(avg_start, avg_end):
            avg_x += float(points[j]["ts"])
            avg_y += float(points[j].get(value_key) or 0.0)
        avg_x /= avg_len
        avg_y /= avg_len

        ax = float(points[a]["ts"])
        ay = float(points[a].get(value_key) or 0.0)
        max_area = -1.0
        next_a = start
        for j in range(start, end):
            px = float(points[j]["ts"])
            py = float(points[j].get(value_key) or 0.0)
            area = abs((ax - avg_x) * (py - ay) - (ax - px) * (avg_y - ay)) * 0.5
            if area > max_area:
                max_area = area
                next_a = j
        sampled.append(points[next_a])
        a = next_a
    sampled.append(points[-1])
    return sampled


def downsample_uniform(points: list[dict[str, Any]], max_points: int = 360) -> list[dict[str, Any]]:
    n = len(points)
    if n <= max_points or max_points < 2:
        return points
    step = (n - 1) / (max_points - 1)
    idxs = sorted({min(n - 1, int(round(i * step))) for i in range(max_points)})
    return [points[i] for i in idxs]


def build_charge_comparison(db: Database, charge_id_a: str, charge_id_b: str) -> dict[str, Any]:
    def curve_by_soc(cid: str) -> dict[str, Any] | None:
        meta = db.query_one("SELECT * FROM charges WHERE id = ?", (cid,))
        if not meta:
            return None
        rows = db.query_all(
            "SELECT soc, power_kw, batt_temp_c FROM telemetry_1hz WHERE charge_id = ? AND soc IS NOT NULL ORDER BY ts ASC",
            (cid,),
        )
        buckets: dict[int, dict[str, list[float]]] = {}
        for r in rows:
            s_bin = int(max(0, min(100, round(float(r["soc"])))))
            entry = buckets.setdefault(s_bin, {"kw": [], "temp": []})
            if r["power_kw"] is not None:
                entry["kw"].append(abs(float(r["power_kw"])))
            if r["batt_temp_c"] is not None:
                entry["temp"].append(float(r["batt_temp_c"]))
        bins = [
            {
                "soc": s,
                "kw": round(sum(v["kw"]) / len(v["kw"]), 2) if v["kw"] else None,
                "battTempC": round(sum(v["temp"]) / len(v["temp"]), 1) if v["temp"] else None,
            }
            for s, v in sorted(buckets.items())
        ]
        return {"charge": _charge_dict(meta), "bins": bins}

    return {"a": curve_by_soc(charge_id_a), "b": curve_by_soc(charge_id_b)}


def _trip_dict(row: Any) -> dict[str, Any]:
    return {
        "id": row["id"],
        "vin": row["vin"],
        "source": row["source"],
        "startTs": row["start_ts"],
        "endTs": row["end_ts"],
        "distanceKm": row["distance_km"],
        "durationS": row["duration_s"],
        "startSoc": row["start_soc"],
        "endSoc": row["end_soc"],
        "consumedKwh": row["consumed_kwh"],
        "regenKwh": row["regen_kwh"],
        "netKwh": row["net_kwh"],
        "avgKwhPer100km": row["avg_kwh_per_100km"],
        "maxSpeedKmh": row["max_speed_kmh"],
        "avgSpeedKmh": row["avg_speed_kmh"],
        "ascentM": row["ascent_m"],
        "descentM": row["descent_m"],
        "startLat": row["start_lat"],
        "startLon": row["start_lon"],
        "endLat": row["end_lat"],
        "endLon": row["end_lon"],
        "costTry": row["cost_try"],
        "unitPriceTry": row["unit_price_try"],
        "costSource": row["cost_source"],
        "outsideTempAvgC": row["outside_temp_avg_c"],
        "battTempAvgC": row["batt_temp_avg_c"],
        "sohPct": row["soh_pct"],
        "profileName": row["profile_name"],
        "pointCount": row["point_count"],
    }


def _charge_dict(row: Any) -> dict[str, Any]:
    return {
        "id": row["id"],
        "vin": row["vin"],
        "source": row["source"],
        "startTs": row["start_ts"],
        "endTs": row["end_ts"],
        "isDc": bool(row["is_dc"]),
        "startSoc": row["start_soc"],
        "endSoc": row["end_soc"],
        "peakKw": row["peak_kw"],
        "avgKw": row["avg_kw"],
        "energyKwh": row["energy_kwh"],
        "durationS": row["duration_s"],
        "lat": row["lat"],
        "lon": row["lon"],
        "battTempStartC": row["batt_temp_start_c"],
        "battTempEndC": row["batt_temp_end_c"],
        "battTempMaxC": row["batt_temp_max_c"],
        "outsideTempC": row["outside_temp_c"],
        "costTry": row["cost_try"],
        "unitPriceTry": row["unit_price_try"],
        "costOverride": bool(row["cost_override"]),
        "currency": row["currency"],
        "sohPct": row["soh_pct"],
        "pointCount": row["point_count"],
    }


def get_trip_detail(db: Database, trip_id: str, max_points: int = 360) -> dict[str, Any] | None:
    row = db.query_one("SELECT * FROM trips WHERE id = ?", (trip_id,))
    if not row:
        return None
    raw_rows = db.query_all(
        """
        SELECT ts, lat, lon, heading, altitude_m, speed_kmh, power_kw, soc, consumed_kwh, regen_kwh, batt_temp_c, outside_temp_c
        FROM telemetry_1hz WHERE trip_id = ? ORDER BY ts ASC
        """,
        (trip_id,),
    )
    pts = [
        {
            "ts": r["ts"],
            "lat": r["lat"],
            "lon": r["lon"],
            "heading": r["heading"],
            "altitudeM": r["altitude_m"],
            "speedKmh": r["speed_kmh"],
            "powerKw": r["power_kw"],
            "soc": r["soc"],
            "consumedKwh": r["consumed_kwh"],
            "regenKwh": r["regen_kwh"],
            "battTempC": r["batt_temp_c"],
            "outsideTempC": r["outside_temp_c"],
        }
        for r in raw_rows
    ]
    return {"trip": _trip_dict(row), "points": downsample_uniform(pts, max_points)}


def get_charge_detail(db: Database, charge_id: str, max_points: int = 360) -> dict[str, Any] | None:
    row = db.query_one("SELECT * FROM charges WHERE id = ?", (charge_id,))
    if not row:
        return None
    raw_rows = db.query_all(
        """
        SELECT ts, soc, power_kw, voltage_v, current_a, batt_temp_c, outside_temp_c
        FROM telemetry_1hz WHERE charge_id = ? ORDER BY ts ASC
        """,
        (charge_id,),
    )
    pts = [
        {
            "ts": r["ts"],
            "soc": r["soc"],
            "powerKw": abs(float(r["power_kw"])) if r["power_kw"] is not None else None,
            "voltageV": r["voltage_v"],
            "currentA": r["current_a"],
            "battTempC": r["batt_temp_c"],
            "outsideTempC": r["outside_temp_c"],
        }
        for r in raw_rows
    ]
    return {"charge": _charge_dict(row), "points": downsample_lttb(pts, "powerKw", max_points)}


def export_trip_csv(db: Database, trip_id: str) -> str | None:
    if not db.query_one("SELECT id FROM trips WHERE id = ?", (trip_id,)):
        return None
    rows = db.query_all(
        """
        SELECT ts, lat, lon, heading, altitude_m, speed_kmh, power_kw, soc, range_km,
               odometer_km, consumed_kwh, regen_kwh, batt_temp_c, outside_temp_c
        FROM telemetry_1hz WHERE trip_id = ? ORDER BY ts ASC
        """,
        (trip_id,),
    )
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(
        ["iso_time", "ts_ms", "lat", "lon", "heading", "altitude_m", "speed_kmh", "power_kw", "soc", "range_km", "odometer_km", "consumed_kwh", "regen_kwh", "batt_temp_c", "outside_temp_c"]
    )
    for r in rows:
        iso = datetime.fromtimestamp(float(r["ts"]) / 1000.0, tz=timezone.utc).isoformat()
        writer.writerow([iso, r["ts"], r["lat"], r["lon"], r["heading"], r["altitude_m"], r["speed_kmh"], r["power_kw"], r["soc"], r["range_km"], r["odometer_km"], r["consumed_kwh"], r["regen_kwh"], r["batt_temp_c"], r["outside_temp_c"]])
    return buf.getvalue()


def export_trip_gpx(db: Database, trip_id: str) -> str | None:
    trip = db.query_one("SELECT * FROM trips WHERE id = ?", (trip_id,))
    if not trip:
        return None
    rows = db.query_all(
        """
        SELECT ts, lat, lon, altitude_m, speed_kmh, power_kw, soc, heading
        FROM telemetry_1hz
        WHERE trip_id = ? AND lat IS NOT NULL AND lon IS NOT NULL
        ORDER BY ts ASC
        """,
        (trip_id,),
    )
    gpx = ET.Element(
        "gpx",
        {
            "version": "1.1",
            "creator": "MG Takip Self-Hosted",
            "xmlns": "http://www.topografix.com/GPX/1/1",
        },
    )
    trk = ET.SubElement(gpx, "trk")
    name = ET.SubElement(trk, "name")
    name.text = f"MG4 Trip {trip_id}"
    trkseg = ET.SubElement(trk, "trkseg")
    for r in rows:
        trkpt = ET.SubElement(trkseg, "trkpt", {"lat": f"{float(r['lat']):.6f}", "lon": f"{float(r['lon']):.6f}"})
        if r["altitude_m"] is not None:
            ele = ET.SubElement(trkpt, "ele")
            ele.text = f"{float(r['altitude_m']):.1f}"
        t_el = ET.SubElement(trkpt, "time")
        t_el.text = datetime.fromtimestamp(float(r["ts"]) / 1000.0, tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        ext = ET.SubElement(trkpt, "extensions")
        for tag, col in (("speed_kmh", "speed_kmh"), ("power_kw", "power_kw"), ("soc", "soc"), ("heading", "heading")):
            if r[col] is not None:
                el = ET.SubElement(ext, tag)
                el.text = str(round(float(r[col]), 2))
    return '<?xml version="1.0" encoding="UTF-8"?>\n' + ET.tostring(gpx, encoding="unicode")


def export_charge_csv(db: Database, charge_id: str) -> str | None:
    if not db.query_one("SELECT id FROM charges WHERE id = ?", (charge_id,)):
        return None
    rows = db.query_all(
        """
        SELECT ts, soc, power_kw, voltage_v, current_a, batt_temp_c, outside_temp_c, is_dc
        FROM telemetry_1hz WHERE charge_id = ? ORDER BY ts ASC
        """,
        (charge_id,),
    )
    buf = io.StringIO()
    writer = csv.writer(buf)
    writer.writerow(["iso_time", "ts_ms", "soc", "power_kw", "voltage_v", "current_a", "batt_temp_c", "outside_temp_c", "is_dc"])
    for r in rows:
        iso = datetime.fromtimestamp(float(r["ts"]) / 1000.0, tz=timezone.utc).isoformat()
        p = abs(float(r["power_kw"])) if r["power_kw"] is not None else None
        writer.writerow([iso, r["ts"], r["soc"], p, r["voltage_v"], r["current_a"], r["batt_temp_c"], r["outside_temp_c"], r["is_dc"]])
    return buf.getvalue()


def build_health_report(
    db: Database,
    cfg: ServerConfig,
    vin: str,
    months: int = 12,
    min_trip_distance_km: float = 0.0,
) -> dict[str, Any]:
    v = vin.upper()
    min_km = max(0.0, float(min_trip_distance_km))
    soh_rows = db.query_all(
        """
        SELECT ts, soh_pct FROM telemetry_1hz
        WHERE vin = ? AND soh_pct IS NOT NULL AND soh_pct > 0
        ORDER BY ts ASC
        """,
        (v,),
    )
    latest_soh = float(soh_rows[-1]["soh_pct"]) if soh_rows else None
    soh_trend = downsample_uniform([{"ts": r["ts"], "sohPct": r["soh_pct"]} for r in soh_rows], 60)

    tyre_row = db.query_one(
        """
        SELECT ts, tyre_fl_bar, tyre_fr_bar, tyre_rl_bar, tyre_rr_bar,
               tyre_fl_temp_c, tyre_fr_temp_c, tyre_rl_temp_c, tyre_rr_temp_c
        FROM telemetry_1hz
        WHERE vin = ? AND (tyre_fl_bar IS NOT NULL OR tyre_fl_temp_c IS NOT NULL)
        ORDER BY ts DESC LIMIT 1
        """,
        (v,),
    )
    tyres = None
    if tyre_row:
        tyres = {
            "ts": tyre_row["ts"],
            "fl": {"bar": tyre_row["tyre_fl_bar"], "tempC": tyre_row["tyre_fl_temp_c"]},
            "fr": {"bar": tyre_row["tyre_fr_bar"], "tempC": tyre_row["tyre_fr_temp_c"]},
            "rl": {"bar": tyre_row["tyre_rl_bar"], "tempC": tyre_row["tyre_rl_temp_c"]},
            "rr": {"bar": tyre_row["tyre_rr_bar"], "tempC": tyre_row["tyre_rr_temp_c"]},
        }

    btemp_row = db.query_one(
        """
        SELECT MIN(batt_temp_c) AS min_c, AVG(batt_temp_c) AS avg_c, MAX(batt_temp_c) AS max_c
        FROM telemetry_1hz WHERE vin = ? AND batt_temp_c IS NOT NULL
        """,
        (v,),
    )
    batt_stats = (
        {
            "minC": round(float(btemp_row["min_c"]), 1),
            "avgC": round(float(btemp_row["avg_c"]), 1),
            "maxC": round(float(btemp_row["max_c"]), 1),
        }
        if btemp_row and btemp_row["avg_c"] is not None
        else None
    )

    monthly_map: dict[str, dict[str, Any]] = {}
    for r in db.query_all(
        """
        SELECT start_ts, distance_km, consumed_kwh, regen_kwh, net_kwh, cost_try
        FROM trips
        WHERE vin = ? AND (? <= 0 OR COALESCE(distance_km, 0) >= ?)
        """,
        (v, min_km, min_km),
    ):
        m = datetime.fromtimestamp(float(r["start_ts"]) / 1000.0, tz=timezone.utc).strftime("%Y-%m")
        entry = monthly_map.setdefault(
            m,
            {"month": m, "distanceKm": 0.0, "consumedKwh": 0.0, "regenKwh": 0.0, "netKwh": 0.0, "tripCostTry": 0.0, "chargedKwh": 0.0, "chargeCostTry": 0.0, "tripCount": 0, "chargeCount": 0},
        )
        entry["distanceKm"] += float(r["distance_km"] or 0.0)
        entry["consumedKwh"] += float(r["consumed_kwh"] or 0.0)
        entry["regenKwh"] += float(r["regen_kwh"] or 0.0)
        entry["netKwh"] += float(r["net_kwh"] or 0.0)
        entry["tripCostTry"] += float(r["cost_try"] or 0.0)
        entry["tripCount"] += 1

    for r in db.query_all("SELECT start_ts, energy_kwh, cost_try FROM charges WHERE vin = ?", (v,)):
        m = datetime.fromtimestamp(float(r["start_ts"]) / 1000.0, tz=timezone.utc).strftime("%Y-%m")
        entry = monthly_map.setdefault(
            m,
            {"month": m, "distanceKm": 0.0, "consumedKwh": 0.0, "regenKwh": 0.0, "netKwh": 0.0, "tripCostTry": 0.0, "chargedKwh": 0.0, "chargeCostTry": 0.0, "tripCount": 0, "chargeCount": 0},
        )
        entry["chargedKwh"] += float(r["energy_kwh"] or 0.0)
        entry["chargeCostTry"] += float(r["cost_try"] or 0.0)
        entry["chargeCount"] += 1

    monthly = []
    for m in sorted(monthly_map.keys(), reverse=True)[:months]:
        e = monthly_map[m]
        e["distanceKm"] = round(e["distanceKm"], 1)
        e["consumedKwh"] = round(e["consumedKwh"], 2)
        e["regenKwh"] = round(e["regenKwh"], 2)
        e["netKwh"] = round(e["netKwh"], 2)
        e["tripCostTry"] = round(e["tripCostTry"], 2)
        e["chargedKwh"] = round(e["chargedKwh"], 2)
        e["chargeCostTry"] = round(e["chargeCostTry"], 2)
        e["avgKwhPer100km"] = round((e["netKwh"] / e["distanceKm"]) * 100.0, 2) if e["distanceKm"] > 0 else None
        monthly.append(e)

    return {
        "vin": v,
        "latestSohPct": latest_soh,
        "sohTrend": soh_trend,
        "tyres": tyres,
        "batteryTemp": batt_stats,
        "weightedEnergyPriceTry": compute_weighted_energy_price(db, cfg, v),
        "monthly": monthly,
    }
