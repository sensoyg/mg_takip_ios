from __future__ import annotations

import bisect
import csv
import io
import json
import logging
import math
import re
import time
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from typing import Any

from .config import ServerConfig
from .cost import compute_weighted_energy_price, default_charge_unit_price, recalculate_weighted_trips
from .db import Database
from .saic.telemetry import is_valid_coordinate

logger = logging.getLogger("mgtakip.telemetry")

CHARGE_GAP_MS = 10 * 60_000.0  # legacy alias
DC_CHARGE_GAP_MS = 15 * 60_000.0
AC_CHARGE_SLEEP_GAP_MS = 120 * 60_000.0  # covers 20 min daytime & 60 min night poller wakes
TRIP_GAP_MS = 20 * 60_000.0
READY_TRIP_GAP_MS = 30 * 60_000.0
READY_STREAM_GAP_MS = 10_000.0  # active 1 Hz READY stream (legacy APK compatibility)
CHARGE_SAME_LOCATION_KM = 0.35
DEFAULT_BATTERY_CAPACITY_KWH = 61.7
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


def _strict_flag_01(val: Any) -> int | None:
    """Strict binary flag parser: only 0/1 (or bool) accepted; sleep/sentinel codes return None."""
    if val is None:
        return None
    if isinstance(val, bool):
        return 1 if val else 0
    f = _opt_float(val)
    if f is None:
        return None
    if f == 1.0:
        return 1
    if f == 0.0:
        return 0
    return None


def _opt_int_range(val: Any, lo: int, hi: int) -> int | None:
    if val is None or isinstance(val, bool):
        return None
    f = _opt_float(val)
    if f is None:
        return None
    n = int(round(f))
    if abs(f - n) > 1e-6:
        return None
    return n if lo <= n <= hi else None


def _opt_code_or_label(val: Any, max_len: int = 16) -> int | str | None:
    if val is None or isinstance(val, bool):
        return None
    if isinstance(val, str):
        s = val.strip()[:max_len]
        if not s:
            return None
        try:
            f = float(s)
            if math.isfinite(f) and abs(f - round(f)) <= 1e-6:
                return int(round(f))
        except ValueError:
            pass
        return s
    f = _opt_float(val)
    if f is None:
        return None
    return int(round(f)) if abs(f - round(f)) <= 1e-6 else None


def _opt_short_str(val: Any, max_len: int = 16) -> str | None:
    if not isinstance(val, str):
        return None
    s = val.strip()[:max_len]
    return s if s else None


AC_CURRENT_CODE_TO_AMPS: dict[int, int] = {1: 6, 2: 8, 3: 16}
AC_CURRENT_CODE_TO_LABEL: dict[int, str] = {1: "6A", 2: "8A", 3: "16A", 4: "MAX"}
AC_CURRENT_VALID_AMPS = (0, 6, 8, 16)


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


def _sanitize_tyre_bar(val: float | None) -> float | None:
    if val is None:
        return None
    f = float(val)
    return f if 0.5 <= f <= 6.0 else None


def _sanitize_tyre_temp_c(val: float | None) -> float | None:
    if val is None:
        return None
    f = float(val)
    return f if -40.0 <= f <= 120.0 else None


def _is_vhal_placeholder_tyres(
    fl_bar: float | None,
    fr_bar: float | None,
    rl_bar: float | None,
    rr_bar: float | None,
    fl_temp: float | None,
    fr_temp: float | None,
    rl_temp: float | None,
    rr_temp: float | None,
    speed_kmh: float | None = None,
) -> bool:
    if any(v is None for v in (fl_temp, fr_temp, rl_temp, rr_temp)):
        return False
    if speed_kmh is not None and float(speed_kmh) >= 2.0:
        return False
    bars = (fl_bar, fr_bar, rl_bar, rr_bar)
    temps = (float(fl_temp), float(fr_temp), float(rl_temp), float(rr_temp))  # type: ignore[arg-type]
    return all(b is None or abs(float(b) - 2.20) <= 0.01 for b in bars) and all(
        abs(t - 30.0) <= 0.1 for t in temps
    )


def normalize_point(raw: dict[str, Any]) -> dict[str, Any] | None:
    ts = _normalize_ts_ms(_pick(raw, "ts", "timestampMs", "timestamp_ms", "utc"))
    if ts is None:
        return None
    lat = _opt_float(_pick(raw, "lat", "latitude"))
    lon = _opt_float(_pick(raw, "lon", "lng", "longitude"))
    if not is_valid_coordinate(lat, lon):
        lat = lon = None
    speed_kmh = _opt_float(_pick(raw, "speedKmh", "speed_kmh", "speed"))
    tyre_fl_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreFlBar", "tyre_fl_bar")))
    tyre_fr_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreFrBar", "tyre_fr_bar")))
    tyre_rl_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreRlBar", "tyre_rl_bar")))
    tyre_rr_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreRrBar", "tyre_rr_bar")))
    tyre_fl_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreFlTempC", "tyre_fl_temp_c")))
    tyre_fr_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreFrTempC", "tyre_fr_temp_c")))
    tyre_rl_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreRlTempC", "tyre_rl_temp_c")))
    tyre_rr_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreRrTempC", "tyre_rr_temp_c")))
    if _is_vhal_placeholder_tyres(
        tyre_fl_bar,
        tyre_fr_bar,
        tyre_rl_bar,
        tyre_rr_bar,
        tyre_fl_temp_c,
        tyre_fr_temp_c,
        tyre_rl_temp_c,
        tyre_rr_temp_c,
        speed_kmh=speed_kmh,
    ):
        tyre_fl_bar = tyre_fr_bar = tyre_rl_bar = tyre_rr_bar = None
        tyre_fl_temp_c = tyre_fr_temp_c = tyre_rl_temp_c = tyre_rr_temp_c = None
    charging = _strict_flag_01(_pick(raw, "charging", "isCharging", "is_charging"))
    is_dc = _strict_flag_01(_pick(raw, "isDc", "is_dc", "dcfc", "isDcfc"))
    raw_ready = _strict_flag_01(_pick(raw, "ready", "isReady", "is_ready"))
    ready = raw_ready
    raw_sid = _pick(raw, "readySessionId", "ready_session_id")
    ready_session_id = str(raw_sid).strip()[:80] if isinstance(raw_sid, str) and raw_sid.strip() else None
    ac_current_code = _opt_int_range(_pick(raw, "acCurrentCode", "ac_current_code"), 1, 4)
    raw_limit_a = _opt_int(_pick(raw, "chargeCurrentLimitA", "charge_current_limit_a"))
    if ac_current_code == 4:
        charge_current_limit_a = None
    else:
        charge_current_limit_a = raw_limit_a if raw_limit_a in AC_CURRENT_VALID_AMPS else None
        if charge_current_limit_a is None and ac_current_code in AC_CURRENT_CODE_TO_AMPS:
            charge_current_limit_a = AC_CURRENT_CODE_TO_AMPS[ac_current_code]
    charge_current_limit_label = _opt_short_str(_pick(raw, "chargeCurrentLimitLabel", "charge_current_limit_label"), 8)
    if charge_current_limit_label is None and ac_current_code in AC_CURRENT_CODE_TO_LABEL:
        charge_current_limit_label = AC_CURRENT_CODE_TO_LABEL[ac_current_code]
    raw_target_soc = _opt_float(_pick(raw, "targetSoc", "target_soc"))
    target_soc = raw_target_soc if raw_target_soc is not None and 0.0 < raw_target_soc <= 100.0 else None
    return {
        "ts": ts,
        "lat": lat,
        "lon": lon,
        "heading": _opt_float(_pick(raw, "heading", "bearing")),
        "altitude_m": _opt_float(_pick(raw, "altitudeM", "altitude_m", "elevationM", "elevation")),
        "speed_kmh": speed_kmh,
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
        "tyre_fl_bar": tyre_fl_bar,
        "tyre_fr_bar": tyre_fr_bar,
        "tyre_rl_bar": tyre_rl_bar,
        "tyre_rr_bar": tyre_rr_bar,
        "tyre_fl_temp_c": tyre_fl_temp_c,
        "tyre_fr_temp_c": tyre_fr_temp_c,
        "tyre_rl_temp_c": tyre_rl_temp_c,
        "tyre_rr_temp_c": tyre_rr_temp_c,
        "charging": charging,
        "is_dc": is_dc,
        "drive_mode": _pick(raw, "driveMode", "drive_mode"),
        "regen_level": _pick(raw, "regenLevel", "regen_level"),
        "hvac_setpoint_c": _opt_float(_pick(raw, "hvacSetpointC", "hvac_setpoint_c")),
        "ready": ready,
        "ready_session_id": ready_session_id,
        "climate_on": _strict_flag_01(_pick(raw, "climateOn", "climate_on")),
        "hvac_fan_level": _opt_int_range(_pick(raw, "hvacFanLevel", "hvac_fan_level"), 0, 10),
        "hvac_ac_on": _strict_flag_01(_pick(raw, "hvacAcOn", "hvac_ac_on")),
        "hvac_auto_on": _strict_flag_01(_pick(raw, "hvacAutoOn", "hvac_auto_on")),
        "hvac_eco_on": _strict_flag_01(_pick(raw, "hvacEcoOn", "hvac_eco_on")),
        "hvac_loop_mode": _opt_int_range(_pick(raw, "hvacLoopMode", "hvac_loop_mode"), 0, 2),
        "hvac_defrost_front": _strict_flag_01(_pick(raw, "hvacDefrostFront", "hvac_defrost_front")),
        "hvac_defrost_rear": _strict_flag_01(_pick(raw, "hvacDefrostRear", "hvac_defrost_rear")),
        "hvac_air_flow": _opt_int_range(_pick(raw, "hvacAirFlow", "hvac_air_flow"), 0, 6),
        "seat_heat_left": _opt_int_range(_pick(raw, "seatHeatLeft", "seat_heat_left"), 0, 3),
        "seat_heat_right": _opt_int_range(_pick(raw, "seatHeatRight", "seat_heat_right"), 0, 3),
        "steering_heat": _strict_flag_01(_pick(raw, "steeringHeat", "steering_heat")),
        "battery_heat": _strict_flag_01(_pick(raw, "batteryHeat", "battery_heat")),
        "gun_connected": _strict_flag_01(_pick(raw, "gunConnected", "gun_connected")),
        "target_soc": target_soc,
        "charge_current_limit_a": charge_current_limit_a,
        "ac_current_code": ac_current_code,
        "charge_current_limit_label": charge_current_limit_label,
        "charge_port_locked": _strict_flag_01(_pick(raw, "chargePortLocked", "charge_port_locked")),
        "locked": _strict_flag_01(_pick(raw, "locked")),
        "doors_open": _opt_int_range(_pick(raw, "doorsOpen", "doors_open"), 0, 4),
        "gear": _opt_code_or_label(_pick(raw, "gear"), 8),
        "in_park": _strict_flag_01(_pick(raw, "inPark", "in_park")),
        "one_pedal": _strict_flag_01(_pick(raw, "onePedal", "one_pedal")),
    }


def _vehicle_battery_capacity_kwh(conn: Any, vin: str) -> float:
    row = conn.execute("SELECT battery_capacity_kwh FROM vehicles WHERE vin = ?", (vin.upper(),)).fetchone()
    if row and row["battery_capacity_kwh"] is not None:
        val = float(row["battery_capacity_kwh"])
        if 10.0 <= val <= 200.0:
            return val
    return DEFAULT_BATTERY_CAPACITY_KWH


def _rollup(conn: Any, key: str, sid: str, earliest: float | None, vin: str) -> dict:
    """Resume strictly ordered uploads. Replay on corrections or session reconciliation."""
    assert key in ("trip_id", "charge_id")
    saved = conn.execute("SELECT state FROM session_rollups WHERE id=?", (sid,)).fetchone()
    state = json.loads(saved[0]) if saved else {}
    if earliest is None or not state or earliest <= state["ts"]:
        state = dict(ts=0, count=0, first={}, last={}, sums={}, counts={}, maxima={},
                     gain=0, loss=0, gps=0, consumed=0, regen=0, energy=0)
    first, last = state["first"], state["last"]
    sums, counts, maxima = state["sums"], state["counts"], state["maxima"]
    rows = conn.execute(
        f"""SELECT ts, lat, lon, altitude_m, speed_kmh, power_kw, soc, odometer_km,
                   consumed_kwh, regen_kwh, outside_temp_c, batt_temp_c, soh_pct, is_dc
            FROM telemetry_1hz WHERE {key}=? AND ts>? ORDER BY ts""", (sid, state["ts"]))
    for row in rows:
        dt = (row["ts"] - state["ts"]) / 3600000
        power = row["power_kw"]
        if state["count"]:
            prev = state["prev_power"]
            if key == "charge_id":
                if dt <= 5 / 60:
                    state["energy"] += (abs(prev or 0) + abs(power or 0)) * dt / 2
                elif state["prev_soc"] is not None and row["soc"] is not None:
                    delta = max(0, row["soc"] - state["prev_soc"])
                    state["energy"] += delta * _vehicle_battery_capacity_kwh(conn, vin) / 100
            elif dt <= 0.1 and prev is not None and power is not None:
                energy = (prev + power) * dt / 2
                state["consumed" if energy >= 0 else "regen"] += abs(energy)
        state.setdefault("start", row["ts"])
        state.update(ts=row["ts"], prev_power=power, prev_soc=row["soc"])
        state["count"] += 1
        if row["lat"] is not None and row["lon"] is not None:
            coord = [row["lat"], row["lon"]]
            if "coord" in last:
                km = _haversine_km(*last["coord"], *coord)
                if km < 2:
                    state["gps"] += km
            first.setdefault("coord", coord)
            last["coord"] = coord
        alt = row["altitude_m"]
        if alt is not None:
            diff = alt - state.setdefault("ref", alt)
            if abs(diff) >= ELEVATION_THRESHOLD_M:
                state["gain" if diff > 0 else "loss"] += abs(diff)
                state["ref"] = alt
        for field in ("soc", "odometer_km", "power_kw", "speed_kmh", "altitude_m",
                      "consumed_kwh", "regen_kwh", "outside_temp_c", "batt_temp_c", "soh_pct", "is_dc"):
            v = row[field]
            if v is None or (field == "odometer_km" and v <= 0):
                continue
            if field == "power_kw":
                v = abs(v)
                if v <= 0.05:
                    continue
            maxima[field] = max(maxima.get(field, v), v)
            if field == "speed_kmh" and v <= 0.5:
                continue
            first.setdefault(field, v)
            last[field] = v
            sums[field] = sums.get(field, 0) + v
            counts[field] = counts.get(field, 0) + 1
    conn.execute("INSERT OR REPLACE INTO session_rollups VALUES (?, ?)", (sid, json.dumps(state)))
    return state


def _avg(state: dict, key: str, digits: int = 1) -> float | None:
    n = state["counts"].get(key, 0)
    return round(state["sums"][key] / n, digits) if n else None


def _recompute_charge_summary(conn: Any, db: Database, cfg: ServerConfig, charge_id: str, vin: str,
                              earliest: float | None = None) -> None:
    st = _rollup(conn, "charge_id", charge_id, earliest, vin)
    if not st["count"]:
        return
    start_ts, end_ts = st["start"], st["ts"]
    first, last, maxima = st["first"], st["last"], st["maxima"]
    duration_s = max(1.0, (end_ts - start_ts) / 1000.0)
    is_dc = int(maxima.get("is_dc") == 1 or maxima.get("power_kw", 0) > 22)
    energy_kwh = round(st["energy"], 3)
    if energy_kwh < 0.05 and last.get("soc", 0) > first.get("soc", 0):
        energy_kwh = round((last["soc"] - first["soc"]) * _vehicle_battery_capacity_kwh(conn, vin) / 100, 3)
    lat, lon = first.get("coord", (None, None))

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
            first.get("soc"),
            last.get("soc"),
            round(maxima["power_kw"], 2) if "power_kw" in maxima else None,
            _avg(st, "power_kw", 2),
            energy_kwh,
            round(duration_s, 1),
            lat,
            lon,
            first.get("batt_temp_c"),
            last.get("batt_temp_c"),
            maxima.get("batt_temp_c"),
            _avg(st, "outside_temp_c", 1),
            cost_try,
            unit_price,
            currency,
            last.get("soh_pct"),
            st["count"],
            time.time() * 1000.0,
            charge_id,
        ),
    )


def _recompute_trip_summary(conn: Any, db: Database, cfg: ServerConfig, trip_id: str, vin: str,
                              earliest: float | None = None) -> None:
    st = _rollup(conn, "trip_id", trip_id, earliest, vin)
    if not st["count"]:
        return
    start_ts, end_ts = st["start"], st["ts"]
    first, last, maxima = st["first"], st["last"], st["maxima"]
    duration_s = max(1.0, (end_ts - start_ts) / 1000.0)
    counts = st["counts"]
    ascent_m = round(st["gain"], 1) if counts.get("altitude_m", 0) >= 2 else None
    descent_m = round(st["loss"], 1) if ascent_m is not None else None
    odo = last.get("odometer_km", 0) - first.get("odometer_km", 0)
    distance_km = round(odo if counts.get("odometer_km", 0) >= 2 and odo >= 0 else st["gps"], 3)
    counter = last.get("consumed_kwh", 0) - first.get("consumed_kwh", 0)
    if counter > 0.005:
        consumed_kwh = round(counter, 3)
        regen_kwh = round(max(0, last.get("regen_kwh", 0) - first.get("regen_kwh", 0)), 3)
    else:
        consumed_kwh, regen_kwh = round(st["consumed"], 3), round(st["regen"], 3)
    net_kwh = round(max(0.0, consumed_kwh - regen_kwh), 3)
    avg_cons = round(net_kwh / distance_km * 100, 2) if distance_km >= 0.3 and net_kwh > 0 else None
    first_coord = first.get("coord", (None, None))
    last_coord = last.get("coord", (None, None))

    existing = conn.execute("SELECT cost_source, cost_try, unit_price_try FROM trips WHERE id = ?", (trip_id,)).fetchone()
    if existing and existing["cost_source"] in ("mg4control", "manual"):
        cost_try = existing["cost_try"]
        unit_price = existing["unit_price_try"]
        cost_source = str(existing["cost_source"])
    else:
        unit_price = compute_weighted_energy_price(db, cfg, vin, at_ms=start_ts)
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
            first.get("soc"),
            last.get("soc"),
            consumed_kwh,
            regen_kwh,
            net_kwh,
            avg_cons,
            round(maxima["speed_kmh"], 1) if maxima.get("speed_kmh", -1) >= 0 else None,
            _avg(st, "speed_kmh", 1),
            ascent_m,
            descent_m,
            first_coord[0],
            first_coord[1],
            last_coord[0],
            last_coord[1],
            cost_try,
            unit_price,
            cost_source,
            _avg(st, "outside_temp_c", 1),
            _avg(st, "batt_temp_c", 1),
            last.get("soh_pct"),
            st["count"],
            time.time() * 1000.0,
            trip_id,
        ),
    )


def _has_charge_continuity(
    conn: Any,
    vin: str,
    prev_end_ts: float,
    next_ts: float,
    prev_lat: float | None,
    prev_lon: float | None,
    next_lat: float | None,
    next_lon: float | None,
    prev_end_soc: float | None,
    next_soc: float | None,
) -> bool:
    if next_ts > prev_end_ts:
        trip_between = conn.execute(
            """
            SELECT 1 FROM trips
            WHERE vin = ? AND COALESCE(distance_km, 0) >= 0.3
              AND start_ts >= ? AND start_ts <= ?
            LIMIT 1
            """,
            (vin, prev_end_ts, next_ts),
        ).fetchone()
        if trip_between:
            return False

        odo_row = conn.execute(
            """
            SELECT MIN(odometer_km) AS min_odo, MAX(odometer_km) AS max_odo
            FROM telemetry_1hz
            WHERE vin = ? AND ts >= ? AND ts <= ? AND odometer_km IS NOT NULL AND odometer_km > 0
            """,
            (vin, prev_end_ts, next_ts),
        ).fetchone()
        if odo_row and odo_row["min_odo"] is not None and odo_row["max_odo"] is not None:
            if float(odo_row["max_odo"]) - float(odo_row["min_odo"]) > 0.5:
                return False

    if (
        prev_lat is not None
        and prev_lon is not None
        and next_lat is not None
        and next_lon is not None
    ):
        if _haversine_km(prev_lat, prev_lon, next_lat, next_lon) > CHARGE_SAME_LOCATION_KM:
            return False

    if prev_end_soc is not None and next_soc is not None:
        if next_soc < prev_end_soc - 2.0:
            return False

    return True


def _find_or_create_charge_session(conn: Any, vin: str, pt: dict[str, Any]) -> str:
    ts = float(pt["ts"])
    is_dc = 1 if int(pt["is_dc"] or 0) == 1 else 0
    gap_ms = DC_CHARGE_GAP_MS if is_dc == 1 else AC_CHARGE_SLEEP_GAP_MS

    rows = conn.execute(
        """
        SELECT id, start_ts, end_ts, lat, lon, end_soc, start_soc
        FROM charges
        WHERE vin = ? AND is_dc = ? AND start_ts <= ? AND COALESCE(end_ts, start_ts) >= ?
        ORDER BY COALESCE(end_ts, start_ts) DESC
        LIMIT 5
        """,
        (vin, is_dc, ts + gap_ms, ts - gap_ms),
    ).fetchall()

    for row in rows:
        cur_start = float(row["start_ts"])
        cur_end = float(row["end_ts"] if row["end_ts"] is not None else cur_start)
        prev_soc = row["end_soc"] if row["end_soc"] is not None else row["start_soc"]
        if ts > cur_end:
            ok = _has_charge_continuity(
                conn,
                vin,
                cur_end,
                ts,
                float(row["lat"]) if row["lat"] is not None else None,
                float(row["lon"]) if row["lon"] is not None else None,
                pt["lat"],
                pt["lon"],
                float(prev_soc) if prev_soc is not None else None,
                pt["soc"],
            )
            if not ok:
                continue
        elif ts < cur_start:
            ok = _has_charge_continuity(
                conn,
                vin,
                ts,
                cur_start,
                pt["lat"],
                pt["lon"],
                float(row["lat"]) if row["lat"] is not None else None,
                float(row["lon"]) if row["lon"] is not None else None,
                pt["soc"],
                float(row["start_soc"]) if row["start_soc"] is not None else None,
            )
            if not ok:
                continue

        sid = str(row["id"])
        new_start = min(cur_start, ts)
        new_end = max(cur_end, ts)
        if new_start != cur_start or new_end != cur_end:
            conn.execute(
                "UPDATE charges SET start_ts = ?, end_ts = ? WHERE id = ?",
                (new_start, new_end, sid),
            )
        return sid

    session_id = f"chg_{vin[-6:]}_{int(ts)}"
    now_ms = time.time() * 1000.0
    conn.execute(
        """
        INSERT OR IGNORE INTO charges (id, vin, source, start_ts, end_ts, is_dc, updated_at)
        VALUES (?, ?, 'mg4control', ?, ?, ?, ?)
        """,
        (session_id, vin, ts, ts, is_dc, now_ms),
    )
    return session_id


def _trip_boundary_broken(conn: Any, vin: str, prev_ts: float, next_ts: float) -> bool:
    if next_ts <= prev_ts:
        return False
    breaker = conn.execute(
        """
        SELECT 1 FROM telemetry_1hz
        WHERE vin = ? AND ts > ? AND ts < ? AND (charging = 1 OR ready = 0)
        LIMIT 1
        """,
        (vin, prev_ts, next_ts),
    ).fetchone()
    return breaker is not None


def _find_or_create_trip_session(
    conn: Any,
    vin: str,
    ts: float,
    *,
    gap_ms: float = TRIP_GAP_MS,
    ready_session_id: str | None = None,
) -> str:
    if ready_session_id:
        existing_sid = conn.execute(
            """
            SELECT trip_id FROM telemetry_1hz
            WHERE vin = ? AND ready_session_id = ? AND trip_id IS NOT NULL
            ORDER BY ts DESC LIMIT 1
            """,
            (vin, ready_session_id),
        ).fetchone()
        if existing_sid and existing_sid["trip_id"]:
            sid = str(existing_sid["trip_id"])
            t_row = conn.execute("SELECT start_ts, end_ts FROM trips WHERE id = ?", (sid,)).fetchone()
            if t_row:
                cur_start = float(t_row["start_ts"])
                cur_end = float(t_row["end_ts"] if t_row["end_ts"] is not None else cur_start)
                new_start = min(cur_start, ts)
                new_end = max(cur_end, ts)
                if new_start != cur_start or new_end != cur_end:
                    conn.execute(
                        "UPDATE trips SET start_ts = ?, end_ts = ? WHERE id = ?",
                        (new_start, new_end, sid),
                    )
                return sid

    rows = conn.execute(
        """
        SELECT id, start_ts, end_ts
        FROM trips
        WHERE vin = ? AND start_ts <= ? AND COALESCE(end_ts, start_ts) >= ?
        ORDER BY COALESCE(end_ts, start_ts) DESC
        LIMIT 5
        """,
        (vin, ts + gap_ms, ts - gap_ms),
    ).fetchall()

    for row in rows:
        if ready_session_id and conn.execute(
            """SELECT 1 FROM telemetry_1hz WHERE trip_id = ?
               AND ready_session_id IS NOT NULL AND ready_session_id != ? LIMIT 1""",
            (row["id"], ready_session_id),
        ).fetchone():
            continue
        cur_start = float(row["start_ts"])
        cur_end = float(row["end_ts"] if row["end_ts"] is not None else cur_start)
        if ts > cur_end and _trip_boundary_broken(conn, vin, cur_end, ts):
            continue
        if ts < cur_start and _trip_boundary_broken(conn, vin, ts, cur_start):
            continue
        sid = str(row["id"])
        new_start = min(cur_start, ts)
        new_end = max(cur_end, ts)
        if new_start != cur_start or new_end != cur_end:
            conn.execute(
                "UPDATE trips SET start_ts = ?, end_ts = ? WHERE id = ?",
                (new_start, new_end, sid),
            )
        return sid

    session_id = f"trp_{vin[-6:]}_{int(ts)}"
    now_ms = time.time() * 1000.0
    conn.execute(
        """
        INSERT OR IGNORE INTO trips (id, vin, source, start_ts, end_ts, updated_at)
        VALUES (?, ?, 'mg4control', ?, ?, ?)
        """,
        (session_id, vin, ts, ts, now_ms),
    )
    return session_id


_VERSION_RE = re.compile(r"^v?(\d+(?:\.\d+)*)$", re.IGNORECASE)
LEGACY_BATT_TEMP_MAX_VERSION = (2, 7, 3, 0)


def _is_legacy_batt_temp_version(version: Any) -> bool:
    if not isinstance(version, str):
        return False
    raw = version.strip()
    if not raw:
        return False
    match = _VERSION_RE.fullmatch(raw)
    if not match:
        return False
    parts = tuple(int(p) for p in match.group(1).split("."))
    return bool(parts) and parts <= LEGACY_BATT_TEMP_MAX_VERSION


def ingest_batch(
    db: Database,
    cfg: ServerConfig,
    payload: dict[str, Any],
    bound_vin: str | None = None,
    *,
    strip_batt_temp: bool = False,
) -> dict[str, Any]:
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
    if strip_batt_temp or _is_legacy_batt_temp_version(payload.get("appVersion") or payload.get("version")):
        for p in points:
            p["batt_temp_c"] = None
    points.sort(key=lambda p: p["ts"])

    touched_trips: set[str] = set()
    touched_charges: set[str] = set()
    inserted_points = 0
    latest_point: dict[str, Any] | None = None

    with db.transaction() as conn:
        active_trip_id: str | None = None
        last_trip_pt_ts: float | None = None
        if points:
            prev_row = conn.execute(
                """
                SELECT ts, trip_id, charging, ready
                FROM telemetry_1hz
                WHERE vin = ? AND ts < ?
                ORDER BY ts DESC LIMIT 1
                """,
                (raw_vin, points[0]["ts"]),
            ).fetchone()
            if prev_row and prev_row["trip_id"] and int(prev_row["charging"] or 0) != 1 and prev_row["ready"] != 0:
                active_trip_id = str(prev_row["trip_id"])
                last_trip_pt_ts = float(prev_row["ts"])

        for pt in points:
            ts = pt["ts"]
            charging = pt["charging"] == 1
            trip_id: str | None = None
            charge_id: str | None = None
            if charging:
                charge_id = _find_or_create_charge_session(conn, raw_vin, pt)
                touched_charges.add(charge_id)
                active_trip_id = None
                last_trip_pt_ts = None
            elif pt["ready_session_id"]:
                trip_id = _find_or_create_trip_session(
                    conn,
                    raw_vin,
                    ts,
                    gap_ms=READY_TRIP_GAP_MS,
                    ready_session_id=pt["ready_session_id"],
                )
                touched_trips.add(trip_id)
                active_trip_id = trip_id
                last_trip_pt_ts = ts
            elif pt["ready"] == 0:
                trip_id = None
                active_trip_id = None
                last_trip_pt_ts = None
            elif pt["ready"] == 1:
                trip_id = _find_or_create_trip_session(conn, raw_vin, ts, gap_ms=READY_TRIP_GAP_MS)
                touched_trips.add(trip_id)
                active_trip_id = trip_id
                last_trip_pt_ts = ts
            else:
                # Legacy APK without explicit ready flag: keep continuous 1 Hz stream under one trip
                is_1hz_cont = (
                    active_trip_id is not None
                    and last_trip_pt_ts is not None
                    and 0 < (ts - last_trip_pt_ts) <= READY_STREAM_GAP_MS
                )
                has_motion = (
                    (pt["speed_kmh"] is not None and pt["speed_kmh"] > 0.5)
                    or (pt["power_kw"] is not None and abs(pt["power_kw"]) > 0.5)
                    or bool(pt["drive_mode"])
                )
                has_gps_near_trip = (
                    pt["lat"] is not None
                    and active_trip_id is not None
                    and last_trip_pt_ts is not None
                    and 0 < (ts - last_trip_pt_ts) <= TRIP_GAP_MS
                )
                if is_1hz_cont or has_motion or has_gps_near_trip:
                    trip_id = _find_or_create_trip_session(conn, raw_vin, ts, gap_ms=TRIP_GAP_MS)
                    touched_trips.add(trip_id)
                    active_trip_id = trip_id
                    last_trip_pt_ts = ts

            conn.execute(
                """
                INSERT OR REPLACE INTO telemetry_1hz (
                  vin, ts, trip_id, charge_id, lat, lon, heading, altitude_m,
                  speed_kmh, power_kw, soc, range_km, odometer_km, voltage_v, current_a,
                  batt_temp_c, outside_temp_c, inside_temp_c, consumed_kwh, regen_kwh, soh_pct,
                  tyre_fl_bar, tyre_fr_bar, tyre_rl_bar, tyre_rr_bar,
                  tyre_fl_temp_c, tyre_fr_temp_c, tyre_rl_temp_c, tyre_rr_temp_c,
                  charging, is_dc, drive_mode, regen_level, hvac_setpoint_c,
                  ready, ready_session_id
                ) VALUES (
                  ?, ?, ?, ?, ?, ?, ?, ?,
                  ?, ?, ?, ?, ?, ?, ?,
                  ?, ?, ?, ?, ?, ?,
                  ?, ?, ?, ?,
                  ?, ?, ?, ?,
                  ?, ?, ?, ?, ?,
                  ?, ?
                )
                """,
                (
                    raw_vin, ts, trip_id, charge_id, pt["lat"], pt["lon"], pt["heading"], pt["altitude_m"],
                    pt["speed_kmh"], pt["power_kw"], pt["soc"], pt["range_km"], pt["odometer_km"], pt["voltage_v"], pt["current_a"],
                    pt["batt_temp_c"], pt["outside_temp_c"], pt["inside_temp_c"], pt["consumed_kwh"], pt["regen_kwh"], pt["soh_pct"],
                    pt["tyre_fl_bar"], pt["tyre_fr_bar"], pt["tyre_rl_bar"], pt["tyre_rr_bar"],
                    pt["tyre_fl_temp_c"], pt["tyre_fr_temp_c"], pt["tyre_rl_temp_c"], pt["tyre_rr_temp_c"],
                    pt["charging"], pt["is_dc"], pt["drive_mode"], pt["regen_level"], pt["hvac_setpoint_c"],
                    pt["ready"], pt["ready_session_id"],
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
                """SELECT id, cost_override, cost_updated_at, energy_kwh, source, point_count, start_ts
                   FROM charges
                   WHERE vin = ? AND ABS(start_ts - ?) <= 120000
                   ORDER BY ABS(start_ts - ?) LIMIT 1""",
                (raw_vin, start_ts, start_ts),
            ).fetchone()
            is_dc = int(_opt_int(_pick(raw_c, "isDc", "is_dc")) or 0)
            energy_kwh = _opt_float(_pick(raw_c, "energyKwh", "energy_kwh"))
            cost_val = _opt_float(_pick(raw_c, "cost", "costTry", "cost_try"))
            unit_val = _opt_float(_pick(raw_c, "unitPrice", "unitPriceTry", "unit_price_try"))
            inc_cost_ts = _normalize_ts_ms(_pick(raw_c, "costUpdatedAt", "cost_updated_at"))
            has_cost = (cost_val is not None and cost_val > 0) or (unit_val is not None and unit_val >= 0)
            if existing and (existing["source"] == "mg4control"
                             or existing["id"] in touched_charges or existing["point_count"]):
                if has_cost:
                    existing_cost_ts = float(existing["cost_updated_at"] or 0.0)
                    can_update = (not existing["cost_override"]) or (
                        inc_cost_ts is not None and inc_cost_ts > existing_cost_ts
                    )
                    if can_update and not (existing["cost_override"] and inc_cost_ts is None):
                        eff_energy = float(existing["energy_kwh"] or energy_kwh or 0.0)
                        upd_unit = unit_val
                        upd_cost = cost_val
                        if upd_unit is None and upd_cost is not None and eff_energy > 0:
                            upd_unit = round(upd_cost / eff_energy, 4)
                        if upd_cost is None and upd_unit is not None and eff_energy > 0:
                            upd_cost = round(upd_unit * eff_energy, 2)
                        now_ms_chg = time.time() * 1000.0
                        conn.execute(
                            """
                            UPDATE charges
                            SET cost_try = ?, unit_price_try = ?, cost_override = 1,
                                currency = ?, updated_at = ?, cost_updated_at = ?
                            WHERE id = ?
                            """,
                            (
                                upd_cost,
                                upd_unit,
                                str(_pick(raw_c, "currency") or "TRY").upper(),
                                now_ms_chg,
                                inc_cost_ts if inc_cost_ts is not None else now_ms_chg,
                                str(existing["id"]),
                            ),
                        )
                        touched_charges.add(str(existing["id"]))
                continue
            if existing and existing["cost_override"]:
                if has_cost and inc_cost_ts is not None and inc_cost_ts > float(existing["cost_updated_at"] or 0.0):
                    eff_energy = float(existing["energy_kwh"] or energy_kwh or 0.0)
                    upd_unit = unit_val
                    upd_cost = cost_val
                    if upd_unit is None and upd_cost is not None and eff_energy > 0:
                        upd_unit = round(upd_cost / eff_energy, 4)
                    if upd_cost is None and upd_unit is not None and eff_energy > 0:
                        upd_cost = round(upd_unit * eff_energy, 2)
                    conn.execute(
                        """
                        UPDATE charges
                        SET cost_try = ?, unit_price_try = ?, cost_override = 1,
                            currency = ?, updated_at = ?, cost_updated_at = ?
                        WHERE id = ?
                        """,
                        (
                            upd_cost,
                            upd_unit,
                            str(_pick(raw_c, "currency") or "TRY").upper(),
                            time.time() * 1000.0,
                            inc_cost_ts,
                            str(existing["id"]),
                        ),
                    )
                continue
            cid = str(existing["id"]) if existing else f"chg_{raw_vin[-6:]}_{int(start_ts)}"
            if not has_cost and energy_kwh and energy_kwh > 0:
                unit_val = default_charge_unit_price(db, cfg, bool(is_dc))
                cost_val = round(energy_kwh * unit_val, 2)
            elif has_cost:
                if unit_val is None and cost_val is not None and energy_kwh and energy_kwh > 0:
                    unit_val = round(cost_val / energy_kwh, 4)
                if cost_val is None and unit_val is not None and energy_kwh and energy_kwh > 0:
                    cost_val = round(unit_val * energy_kwh, 2)
            now_ms_ins = time.time() * 1000.0
            conn.execute(
                """
                INSERT OR REPLACE INTO charges (
                  id, vin, source, start_ts, end_ts, is_dc, start_soc, end_soc,
                  peak_kw, avg_kw, energy_kwh, duration_s, lat, lon,
                  batt_temp_start_c, batt_temp_end_c, batt_temp_max_c, outside_temp_c,
                  cost_try, unit_price_try, cost_override, currency, soh_pct, point_count, updated_at, cost_updated_at
                ) VALUES (?, ?, 'mg4control_history', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                    now_ms_ins,
                    (inc_cost_ts if inc_cost_ts is not None else now_ms_ins) if has_cost else None,
                ),
            )
            imported_charges += 1

        # Merge optional historical finalized trip summaries from MG4Control without splitting existing 1 Hz trips
        imported_trips = 0
        for raw_t in (payload.get("trips") or []):
            if not isinstance(raw_t, dict):
                continue
            start_ts = _normalize_ts_ms(_pick(raw_t, "startTs", "start_ts"))
            if start_ts is None:
                continue
            end_ts = _normalize_ts_ms(_pick(raw_t, "endTs", "end_ts")) or start_ts
            existing = conn.execute(
                """
                SELECT id, source, point_count
                FROM trips
                WHERE vin = ? AND start_ts <= ? AND COALESCE(end_ts, start_ts) >= ?
                ORDER BY point_count DESC, start_ts ASC
                LIMIT 1
                """,
                (raw_vin, end_ts + 120_000.0, start_ts - 120_000.0),
            ).fetchone()
            if existing and str(existing["source"]) == "mg4control" and (
                str(existing["id"]) in touched_trips or int(existing["point_count"] or 0) > 0
            ):
                # Existing 1 Hz trip already covers this time window; preserve its source and 1 Hz metrics
                cost_val = _opt_float(_pick(raw_t, "cost", "costTry", "cost_try"))
                if cost_val is not None and cost_val > 0:
                    conn.execute(
                        "UPDATE trips SET cost_try = ?, cost_source = 'mg4control', updated_at = ? WHERE id = ?",
                        (cost_val, time.time() * 1000.0, str(existing["id"])),
                    )
                imported_trips += 1
                continue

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
                unit_val = compute_weighted_energy_price(db, cfg, raw_vin, at_ms=start_ts)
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

        if points:
            for cid in touched_charges:
                _recompute_charge_summary(conn, db, cfg, cid, raw_vin, points[0]["ts"])
            for tid in touched_trips:
                _recompute_trip_summary(conn, db, cfg, tid, raw_vin, points[0]["ts"])

        # Keep raw points and summaries in one transaction. A minute can span many uploads.
        buckets: dict[int, dict[str, Any]] = {}
        for pt in points:
            b = int(pt["ts"] // SAMPLE_BUCKET_MS) * SAMPLE_BUCKET_MS
            sample = {
                "vin": raw_vin,
                "ts": pt["ts"],
                "source": "mg4control",
                "soc": pt["soc"],
                "rangeKm": pt["range_km"],
                "odometerKm": pt["odometer_km"],
                "extTempC": pt["outside_temp_c"],
                "intTempC": pt["inside_temp_c"],
                "battTempC": pt["batt_temp_c"],
                "sohPct": pt["soh_pct"],
                "tyreFlBar": pt["tyre_fl_bar"],
                "tyreFrBar": pt["tyre_fr_bar"],
                "tyreRlBar": pt["tyre_rl_bar"],
                "tyreRrBar": pt["tyre_rr_bar"],
                "tyreFlTempC": pt["tyre_fl_temp_c"],
                "tyreFrTempC": pt["tyre_fr_temp_c"],
                "tyreRlTempC": pt["tyre_rl_temp_c"],
                "tyreRrTempC": pt["tyre_rr_temp_c"],
                "speedKmh": pt["speed_kmh"],
                "heading": pt["heading"],
                "charging": pt["charging"],
                "chargeCode": None if pt["charging"] is None else 10 if pt["is_dc"] == 1 and pt["charging"] == 1 else (1 if pt["charging"] == 1 else 0),
                "chargingPowerKw": abs(pt["power_kw"]) if pt["charging"] == 1 and pt["power_kw"] is not None else None,
                "chargingVoltageV": pt["voltage_v"] if pt["charging"] == 1 else None,
                "chargingCurrentA": pt["current_a"] if pt["charging"] == 1 else None,
                "driveMode": pt["drive_mode"],
                "regenLevel": pt["regen_level"],
                "hvacSetpointC": pt["hvac_setpoint_c"],
                "ready": pt["ready"],
                "climateOn": pt["climate_on"],
                "hvacFanLevel": pt["hvac_fan_level"],
                "hvacAcOn": pt["hvac_ac_on"],
                "hvacAutoOn": pt["hvac_auto_on"],
                "hvacEcoOn": pt["hvac_eco_on"],
                "hvacLoopMode": pt["hvac_loop_mode"],
                "hvacDefrostFront": pt["hvac_defrost_front"],
                "hvacDefrostRear": pt["hvac_defrost_rear"],
                "hvacAirFlow": pt["hvac_air_flow"],
                "seatHeatLeft": pt["seat_heat_left"],
                "seatHeatRight": pt["seat_heat_right"],
                "steeringHeat": pt["steering_heat"],
                "batteryHeat": pt["battery_heat"],
                "gunConnected": pt["gun_connected"],
                "targetSoc": pt["target_soc"],
                "chargeCurrentLimitA": pt["charge_current_limit_a"],
                "acCurrentCode": pt["ac_current_code"],
                "chargeCurrentLimitLabel": pt["charge_current_limit_label"],
                "chargePortLocked": pt["charge_port_locked"],
                "locked": pt["locked"],
                "doorsOpen": pt["doors_open"],
                "gear": pt["gear"],
                "inPark": pt["in_park"],
                "onePedal": pt["one_pedal"],
                "lat": pt["lat"],
                "lon": pt["lon"],
            }
            bucket = buckets.setdefault(b, {"vin": raw_vin, "source": "mg4control", "sensorTs": {}})
            for field, value in sample.items():
                bucket.setdefault(field, None)
                if field in ("vin", "source", "ts") or value is None:
                    continue
                if field.startswith("charging") and field != "charging" and pt["charging"] != 1:
                    continue
                bucket[field] = value
                bucket["sensorTs"][field] = pt["ts"]
            bucket["ts"] = pt["ts"]
        for start, bucket in buckets.items():
            db.merge_minute(start, bucket)

    if imported_charges:
        recalculate_weighted_trips(db, cfg, raw_vin)
    elif touched_charges:
        # In-order charging cannot affect the thousands of trips that preceded it.
        starts = [db.query_one("SELECT start_ts FROM charges WHERE id = ?", (cid,))
                  for cid in touched_charges]
        recalculate_weighted_trips(db, cfg, raw_vin,
                                   since_ms=min(float(row["start_ts"]) for row in starts if row))

    return {
        "ok": True,
        "vin": raw_vin,
        "ingestedPoints": inserted_points,
        "tripsUpdated": len(touched_trips) + imported_trips,
        "chargesUpdated": len(touched_charges) + imported_charges,
    }


def reconcile_fragmented_sessions(db: Database, cfg: ServerConfig) -> dict[str, int]:
    """Idempotently merges previously fragmented AC charge sessions and split adjacent trips."""
    merged_charges = 0
    merged_trips = 0
    vins_with_merged_charges: set[str] = set()

    with db.transaction() as conn:
        vin_rows = conn.execute(
            """
            SELECT DISTINCT vin FROM charges
            UNION
            SELECT DISTINCT vin FROM trips
            """
        ).fetchall()
        vins = [str(r["vin"]) for r in vin_rows if r["vin"]]

        for vin in vins:
            # Pass 1: Merge fragmented AC charges
            chg_rows = conn.execute(
                "SELECT * FROM charges WHERE vin = ? ORDER BY start_ts ASC",
                (vin,),
            ).fetchall()
            prev_chg: dict[str, Any] | None = None
            dirty_charges: set[str] = set()
            for r in chg_rows:
                cur = dict(r)
                if (
                    prev_chg is not None
                    and not prev_chg["cost_override"]
                    and not cur["cost_override"]
                    and int(prev_chg.get("is_dc") or 0) == 0
                    and int(cur.get("is_dc") or 0) == 0
                ):
                    p_end = float(prev_chg["end_ts"] if prev_chg.get("end_ts") is not None else prev_chg["start_ts"])
                    c_start = float(cur["start_ts"])
                    if c_start - p_end <= AC_CHARGE_SLEEP_GAP_MS:
                        p_soc = prev_chg.get("end_soc") if prev_chg.get("end_soc") is not None else prev_chg.get("start_soc")
                        c_soc = cur.get("start_soc") if cur.get("start_soc") is not None else cur.get("end_soc")
                        if _has_charge_continuity(
                            conn,
                            vin,
                            p_end,
                            c_start,
                            float(prev_chg["lat"]) if prev_chg.get("lat") is not None else None,
                            float(prev_chg["lon"]) if prev_chg.get("lon") is not None else None,
                            float(cur["lat"]) if cur.get("lat") is not None else None,
                            float(cur["lon"]) if cur.get("lon") is not None else None,
                            float(p_soc) if p_soc is not None else None,
                            float(c_soc) if c_soc is not None else None,
                        ):
                            keep_id = str(prev_chg["id"])
                            drop_id = str(cur["id"])
                            conn.execute(
                                "UPDATE telemetry_1hz SET charge_id = ? WHERE charge_id = ?",
                                (keep_id, drop_id),
                            )
                            new_end = max(p_end, float(cur["end_ts"] if cur.get("end_ts") is not None else c_start))
                            conn.execute(
                                "UPDATE charges SET end_ts = ?, lat = COALESCE(lat, ?), lon = COALESCE(lon, ?) WHERE id = ?",
                                (new_end, cur.get("lat"), cur.get("lon"), keep_id),
                            )
                            conn.execute("DELETE FROM session_rollups WHERE id = ?", (drop_id,))
                            conn.execute("DELETE FROM charges WHERE id = ?", (drop_id,))
                            prev_chg["end_ts"] = new_end
                            if cur.get("end_soc") is not None:
                                prev_chg["end_soc"] = cur["end_soc"]
                            if prev_chg.get("lat") is None and cur.get("lat") is not None:
                                prev_chg["lat"] = cur["lat"]
                                prev_chg["lon"] = cur["lon"]
                            dirty_charges.add(keep_id)
                            merged_charges += 1
                            vins_with_merged_charges.add(vin)
                            continue
                prev_chg = cur

            for cid in dirty_charges:
                _recompute_charge_summary(conn, db, cfg, cid, vin)

            # Pass 2: Merge split adjacent mg4control trips (< 5 min gap, no charging/ready=0 break, same spot)
            trp_rows = conn.execute(
                "SELECT * FROM trips WHERE vin = ? ORDER BY start_ts ASC",
                (vin,),
            ).fetchall()
            prev_trp: dict[str, Any] | None = None
            dirty_trips: set[str] = set()
            for r in trp_rows:
                cur = dict(r)
                if prev_trp is not None:
                    p_id = str(prev_trp["id"])
                    c_id = str(cur["id"])
                    p_end = float(prev_trp["end_ts"] if prev_trp.get("end_ts") is not None else prev_trp["start_ts"])
                    c_start = float(cur["start_ts"])
                    gap = c_start - p_end
                    same_src_1hz = str(prev_trp.get("source")) == "mg4control" and str(cur.get("source")) == "mg4control"
                    overlaps = gap <= 0
                    if (same_src_1hz and gap <= 5 * 60_000.0) or (overlaps and same_src_1hz):
                        broken = _trip_boundary_broken(conn, vin, p_end, c_start) if gap > 0 else False
                        if not broken:
                            p_sid_row = conn.execute(
                                "SELECT ready_session_id FROM telemetry_1hz WHERE trip_id = ? AND ready_session_id IS NOT NULL ORDER BY ts DESC LIMIT 1",
                                (p_id,),
                            ).fetchone()
                            c_sid_row = conn.execute(
                                "SELECT ready_session_id FROM telemetry_1hz WHERE trip_id = ? AND ready_session_id IS NOT NULL ORDER BY ts ASC LIMIT 1",
                                (c_id,),
                            ).fetchone()
                            p_sid = str(p_sid_row["ready_session_id"]) if p_sid_row else None
                            c_sid = str(c_sid_row["ready_session_id"]) if c_sid_row else None
                            sid_match = p_sid is not None and c_sid is not None and p_sid == c_sid
                            sid_conflict = p_sid is not None and c_sid is not None and p_sid != c_sid

                            same_spot = True
                            if (
                                prev_trp.get("end_lat") is not None
                                and prev_trp.get("end_lon") is not None
                                and cur.get("start_lat") is not None
                                and cur.get("start_lon") is not None
                            ):
                                dist = _haversine_km(
                                    float(prev_trp["end_lat"]),
                                    float(prev_trp["end_lon"]),
                                    float(cur["start_lat"]),
                                    float(cur["start_lon"]),
                                )
                                same_spot = dist <= CHARGE_SAME_LOCATION_KM

                            if sid_match or (not sid_conflict and same_spot):
                                conn.execute(
                                    "UPDATE telemetry_1hz SET trip_id = ? WHERE trip_id = ?",
                                    (p_id, c_id),
                                )
                                new_end = max(p_end, float(cur["end_ts"] if cur.get("end_ts") is not None else c_start))
                                conn.execute("UPDATE trips SET end_ts = ? WHERE id = ?", (new_end, p_id))
                                conn.execute("DELETE FROM session_rollups WHERE id = ?", (c_id,))
                                conn.execute("DELETE FROM trips WHERE id = ?", (c_id,))
                                prev_trp["end_ts"] = new_end
                                if cur.get("end_lat") is not None:
                                    prev_trp["end_lat"] = cur["end_lat"]
                                    prev_trp["end_lon"] = cur["end_lon"]
                                dirty_trips.add(p_id)
                                merged_trips += 1
                                continue
                prev_trp = cur

            for tid in dirty_trips:
                _recompute_trip_summary(conn, db, cfg, tid, vin)

    for vin in vins_with_merged_charges:
        recalculate_weighted_trips(db, cfg, vin)

    if merged_charges or merged_trips:
        logger.info("Reconciled fragmented sessions: merged_charges=%d merged_trips=%d", merged_charges, merged_trips)
    return {"mergedCharges": merged_charges, "mergedTrips": merged_trips}


def sanitize_vhal_placeholder_tyres(db: Database) -> dict[str, int]:
    """Idempotently clears stationary AAOS VHAL boot default tyre rows (2.20 bar / 30°C on all 4 wheels)."""
    sanitized_rows = 0
    sanitized_samples = 0
    tyre_keys = (
        "tyreFlBar",
        "tyreFrBar",
        "tyreRlBar",
        "tyreRrBar",
        "tyreFlTempC",
        "tyreFrTempC",
        "tyreRlTempC",
        "tyreRrTempC",
    )

    with db.transaction() as conn:
        cur = conn.execute(
            """
            UPDATE telemetry_1hz
            SET tyre_fl_bar = NULL, tyre_fr_bar = NULL, tyre_rl_bar = NULL, tyre_rr_bar = NULL,
                tyre_fl_temp_c = NULL, tyre_fr_temp_c = NULL, tyre_rl_temp_c = NULL, tyre_rr_temp_c = NULL
            WHERE tyre_fl_temp_c IS NOT NULL AND tyre_fr_temp_c IS NOT NULL
              AND tyre_rl_temp_c IS NOT NULL AND tyre_rr_temp_c IS NOT NULL
              AND ABS(tyre_fl_temp_c - 30.0) <= 0.1 AND ABS(tyre_fr_temp_c - 30.0) <= 0.1
              AND ABS(tyre_rl_temp_c - 30.0) <= 0.1 AND ABS(tyre_rr_temp_c - 30.0) <= 0.1
              AND (tyre_fl_bar IS NULL OR ABS(tyre_fl_bar - 2.20) <= 0.01)
              AND (tyre_fr_bar IS NULL OR ABS(tyre_fr_bar - 2.20) <= 0.01)
              AND (tyre_rl_bar IS NULL OR ABS(tyre_rl_bar - 2.20) <= 0.01)
              AND (tyre_rr_bar IS NULL OR ABS(tyre_rr_bar - 2.20) <= 0.01)
              AND COALESCE(speed_kmh, 0) < 2.0
            """
        )
        sanitized_rows = max(0, int(cur.rowcount or 0))

        sample_rows = conn.execute(
            "SELECT vin, ts, json FROM samples WHERE source = 'mg4control' AND json LIKE '%tyreFlTempC%'"
        ).fetchall()
        for row in sample_rows:
            try:
                payload = json.loads(str(row["json"]))
            except json.JSONDecodeError:
                continue
            if not isinstance(payload, dict):
                continue
            if _is_vhal_placeholder_tyres(
                _opt_float(payload.get("tyreFlBar")),
                _opt_float(payload.get("tyreFrBar")),
                _opt_float(payload.get("tyreRlBar")),
                _opt_float(payload.get("tyreRrBar")),
                _opt_float(payload.get("tyreFlTempC")),
                _opt_float(payload.get("tyreFrTempC")),
                _opt_float(payload.get("tyreRlTempC")),
                _opt_float(payload.get("tyreRrTempC")),
                speed_kmh=_opt_float(payload.get("speedKmh")),
            ):
                for key in tyre_keys:
                    payload[key] = None
                conn.execute(
                    """UPDATE samples SET json = ?, revision = (SELECT MAX(revision) + 1 FROM samples)
                       WHERE vin = ? AND ts = ?""",
                    (json.dumps(payload, ensure_ascii=False), row["vin"], row["ts"]),
                )
                sanitized_samples += 1

    if sanitized_rows or sanitized_samples:
        logger.info(
            "Sanitized VHAL placeholder tyre readings: telemetry_1hz=%d samples=%d",
            sanitized_rows,
            sanitized_samples,
        )
    return {"sanitizedTyreRows": sanitized_rows, "sanitizedTyreSamples": sanitized_samples}


def sanitize_mislabelled_batt_temp(db: Database) -> dict[str, int]:
    """One-time cleanup for MG4Control <= 2.7.3.0 reading AC input amps (0x2160f43c) as battTempC."""
    if db.get_kv("migration.sanitize_mislabelled_batt_temp_v1") == "1":
        return {"telemetryRows": 0, "charges": 0, "trips": 0, "rollups": 0, "samples": 0}

    telemetry_rows = 0
    charges_rows = 0
    trips_rows = 0
    rollups_rows = 0
    samples_rows = 0

    with db.transaction() as conn:
        cur = conn.execute("UPDATE telemetry_1hz SET batt_temp_c = NULL WHERE batt_temp_c IS NOT NULL")
        telemetry_rows = max(0, int(cur.rowcount or 0))

        cur = conn.execute(
            """
            UPDATE charges
            SET batt_temp_start_c = NULL, batt_temp_end_c = NULL, batt_temp_max_c = NULL
            WHERE batt_temp_start_c IS NOT NULL OR batt_temp_end_c IS NOT NULL OR batt_temp_max_c IS NOT NULL
            """
        )
        charges_rows = max(0, int(cur.rowcount or 0))

        cur = conn.execute("UPDATE trips SET batt_temp_avg_c = NULL WHERE batt_temp_avg_c IS NOT NULL")
        trips_rows = max(0, int(cur.rowcount or 0))

        rollup_records = conn.execute(
            "SELECT id, state FROM session_rollups WHERE state LIKE '%batt_temp_c%'"
        ).fetchall()
        for row in rollup_records:
            try:
                state = json.loads(str(row["state"]))
            except (TypeError, json.JSONDecodeError):
                continue
            if not isinstance(state, dict):
                continue
            changed = False
            for section in ("first", "last", "sums", "counts", "maxima"):
                bucket = state.get(section)
                if isinstance(bucket, dict) and "batt_temp_c" in bucket:
                    bucket.pop("batt_temp_c", None)
                    changed = True
            if changed:
                conn.execute(
                    "UPDATE session_rollups SET state = ? WHERE id = ?",
                    (json.dumps(state), row["id"]),
                )
                rollups_rows += 1

        sample_records = conn.execute(
            "SELECT vin, ts, json FROM samples WHERE source = 'mg4control' AND json LIKE '%battTempC%'"
        ).fetchall()
        for row in sample_records:
            try:
                payload = json.loads(str(row["json"]))
            except (TypeError, json.JSONDecodeError):
                continue
            if not isinstance(payload, dict):
                continue
            sensor_ts = payload.get("sensorTs")
            has_ts = isinstance(sensor_ts, dict) and "battTempC" in sensor_ts
            if payload.get("battTempC") is not None or has_ts:
                payload["battTempC"] = None
                if has_ts:
                    sensor_ts.pop("battTempC", None)
                conn.execute(
                    """UPDATE samples SET json = ?, revision = (SELECT COALESCE(MAX(revision), 0) + 1 FROM samples)
                       WHERE vin = ? AND ts = ?""",
                    (json.dumps(payload, ensure_ascii=False), row["vin"], row["ts"]),
                )
                samples_rows += 1

        conn.execute(
            "INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)",
            ("migration.sanitize_mislabelled_batt_temp_v1", "1"),
        )

    if any((telemetry_rows, charges_rows, trips_rows, rollups_rows, samples_rows)):
        logger.info(
            "Sanitized mislabelled batt_temp readings: telemetry_1hz=%d charges=%d trips=%d rollups=%d samples=%d",
            telemetry_rows,
            charges_rows,
            trips_rows,
            rollups_rows,
            samples_rows,
        )
    return {
        "telemetryRows": telemetry_rows,
        "charges": charges_rows,
        "trips": trips_rows,
        "rollups": rollups_rows,
        "samples": samples_rows,
    }


def downsample_lttb(points: list[dict[str, Any]], value_key: str, threshold: int = 300) -> list[dict[str, Any]]:
    n = len(points)
    if threshold >= n or threshold <= 2:
        return points
    sampled = [points[0]]
    bucket_size = (n - 2) / (threshold - 2)
    a = 0
    for i in range(threshold - 2):
        start = int(math.floor(i * bucket_size)) + 1
        end = min(int(math.floor((i + 1) * bucket_size)) + 1, n - 1)
        if start >= end:
            continue
        avg_start = end
        avg_end = min(int(math.floor((i + 2) * bucket_size)) + 1, n)
        if avg_start >= avg_end:
            avg_start, avg_end = n - 1, n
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
    existing_ts = sorted(float(p["ts"]) for p in pts if p.get("ts") is not None)
    start_ts = float(row["start_ts"])
    end_ts = float(row["end_ts"] if row["end_ts"] is not None else start_ts)
    sample_rows = db.query_all(
        """
        SELECT ts, json FROM samples
        WHERE vin = ? AND ts >= ? AND ts <= ? AND source != 'mg4control'
        ORDER BY ts ASC
        """,
        (row["vin"], start_ts, end_ts),
    )
    if sample_rows:
        for sr in sample_rows:
            s_ts = float(sr["ts"])
            if existing_ts:
                idx = bisect.bisect_left(existing_ts, s_ts)
                near_prev = idx > 0 and (s_ts - existing_ts[idx - 1]) <= 120_000.0
                near_next = idx < len(existing_ts) and (existing_ts[idx] - s_ts) <= 120_000.0
                if near_prev or near_next:
                    continue
            try:
                payload = json.loads(str(sr["json"]))
            except (TypeError, json.JSONDecodeError):
                continue
            if not isinstance(payload, dict):
                continue
            if _strict_flag_01(payload.get("charging")) != 1:
                continue
            soc = _opt_float(payload.get("soc"))
            power_kw = _opt_float(payload.get("chargingPowerKw"))
            if soc is None or not (0.0 <= soc <= 100.0):
                continue
            if power_kw is None or abs(power_kw) <= 0.05:
                continue
            pts.append(
                {
                    "ts": s_ts,
                    "soc": soc,
                    "powerKw": abs(power_kw),
                    "voltageV": _opt_float(payload.get("chargingVoltageV")),
                    "currentA": _opt_float(payload.get("chargingCurrentA")),
                    "battTempC": _opt_float(payload.get("battTempC")),
                    "outsideTempC": _opt_float(payload.get("extTempC")),
                }
            )
        pts.sort(key=lambda p: float(p["ts"]))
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
