from __future__ import annotations

import asyncio
import copy
import json
import logging
import math
import time
import uuid
from collections import deque
from dataclasses import dataclass, field
from typing import Any

from fastapi import WebSocket

from .saic.telemetry import is_valid_coordinate
from .telemetry import (
    AC_CURRENT_CODE_TO_AMPS,
    AC_CURRENT_CODE_TO_LABEL,
    AC_CURRENT_VALID_AMPS,
    _is_vhal_placeholder_tyres,
    _normalize_ts_ms,
    _opt_code_or_label,
    _opt_float,
    _opt_int,
    _opt_int_range,
    _opt_short_str,
    _pick,
    _sanitize_tyre_bar,
    _sanitize_tyre_temp_c,
    _strict_flag_01,
)

logger = logging.getLogger("mgtakip.live_hub")

MAX_VIEWERS = 32
DEFAULT_STALE_MS = 65_000.0
VIEWER_SEND_TIMEOUT_S = 2.0
VEHICLE_SEND_TIMEOUT_S = 2.0
DEFAULT_COMMAND_TIMEOUT_S = 5.0
HEATED_SEATS_COMMAND_TIMEOUT_S = 10.0
MAX_VIEWER_CONTROL_QUEUE = 8
MAX_VEHICLE_FRAME_BYTES = 64 * 1024
MAX_VIEWER_FRAME_BYTES = 8 * 1024

VHAL_PRIORITY_FIELDS: frozenset[str] = frozenset(
    {
        # Motion / GPS
        "lat",
        "lon",
        "heading",
        "altitudeM",
        "speedKmh",
        # Energy / Drive
        "powerKw",
        "soc",
        "rangeKm",
        "odometerKm",
        "voltageV",
        "currentA",
        "battTempC",
        "extTempC",
        "intTempC",
        "sohPct",
        "consumedKwh",
        "regenKwh",
        "ready",
        "readySessionId",
        "driveMode",
        "regenLevel",
        "gear",
        "inPark",
        "onePedal",
        # Climate
        "climateOn",
        "hvacSetpointC",
        "hvacFanLevel",
        "hvacAcOn",
        "hvacAutoOn",
        "hvacEcoOn",
        "hvacLoopMode",
        "hvacDefrostFront",
        "hvacDefrostRear",
        "hvacAirFlow",
        # Heating
        "seatHeatLeft",
        "seatHeatRight",
        "steeringHeat",
        "batteryHeat",
        # Charging
        "charging",
        "isDc",
        "chargeCode",
        "gunConnected",
        "targetSoc",
        "chargeCurrentLimitA",
        "acCurrentCode",
        "chargeCurrentLimitLabel",
        "chargePortLocked",
        "chargingPowerKw",
        "chargingVoltageV",
        "chargingCurrentA",
        # Body
        "locked",
        "doorsOpen",
        # Tyres
        "tyreFlBar",
        "tyreFrBar",
        "tyreRlBar",
        "tyreRrBar",
        "tyreFlTempC",
        "tyreFrTempC",
        "tyreRlTempC",
        "tyreRrTempC",
    }
)

ISMART_ONLY_FIELDS: frozenset[str] = frozenset(
    {
        "bootOpen",
        "bonnetOpen",
        "windowsOpen",
        "windowsOpenMask",
        "sunroofOpen",
        "auxV",
        "handbrake",
        "chargeAcVoltageV",
        "chargeAcCurrentA",
        "chargeRequestedCurrentA",
        "chargeRemainingMin",
        "chargingDurationMin",
        "mileageSinceChargeKm",
        "energySinceChargeKwh",
        "batteryCapacityKwh",
        "statusTs",
    }
)

_FRAME_TO_1HZ_MAP: tuple[tuple[str, str], ...] = (
    ("ts", "ts"),
    ("lat", "lat"),
    ("lon", "lon"),
    ("heading", "heading"),
    ("altitudeM", "altitude_m"),
    ("speedKmh", "speed_kmh"),
    ("powerKw", "power_kw"),
    ("soc", "soc"),
    ("rangeKm", "range_km"),
    ("odometerKm", "odometer_km"),
    ("voltageV", "voltage_v"),
    ("currentA", "current_a"),
    ("battTempC", "batt_temp_c"),
    ("extTempC", "outside_temp_c"),
    ("intTempC", "inside_temp_c"),
    ("consumedKwh", "consumed_kwh"),
    ("regenKwh", "regen_kwh"),
    ("sohPct", "soh_pct"),
    ("tyreFlBar", "tyre_fl_bar"),
    ("tyreFrBar", "tyre_fr_bar"),
    ("tyreRlBar", "tyre_rl_bar"),
    ("tyreRrBar", "tyre_rr_bar"),
    ("tyreFlTempC", "tyre_fl_temp_c"),
    ("tyreFrTempC", "tyre_fr_temp_c"),
    ("tyreRlTempC", "tyre_rl_temp_c"),
    ("tyreRrTempC", "tyre_rr_temp_c"),
    ("charging", "charging"),
    ("isDc", "is_dc"),
    ("chargeCode", "charge_code"),
    ("gunConnected", "gun_connected"),
    ("targetSoc", "target_soc"),
    ("chargeCurrentLimitA", "charge_current_limit_a"),
    ("acCurrentCode", "ac_current_code"),
    ("chargeCurrentLimitLabel", "charge_current_limit_label"),
    ("chargePortLocked", "charge_port_locked"),
    ("chargingPowerKw", "charging_power_kw"),
    ("chargingVoltageV", "charging_voltage_v"),
    ("chargingCurrentA", "charging_current_a"),
    ("driveMode", "drive_mode"),
    ("regenLevel", "regen_level"),
    ("gear", "gear"),
    ("inPark", "in_park"),
    ("onePedal", "one_pedal"),
    ("climateOn", "climate_on"),
    ("hvacSetpointC", "hvac_setpoint_c"),
    ("hvacFanLevel", "hvac_fan_level"),
    ("hvacAcOn", "hvac_ac_on"),
    ("hvacAutoOn", "hvac_auto_on"),
    ("hvacEcoOn", "hvac_eco_on"),
    ("hvacLoopMode", "hvac_loop_mode"),
    ("hvacDefrostFront", "hvac_defrost_front"),
    ("hvacDefrostRear", "hvac_defrost_rear"),
    ("hvacAirFlow", "hvac_air_flow"),
    ("seatHeatLeft", "seat_heat_left"),
    ("seatHeatRight", "seat_heat_right"),
    ("steeringHeat", "steering_heat"),
    ("batteryHeat", "battery_heat"),
    ("locked", "locked"),
    ("doorsOpen", "doors_open"),
    ("ready", "ready"),
    ("readySessionId", "ready_session_id"),
)


@dataclass
class VehicleConn:
    conn_id: str
    ws: WebSocket
    vin: str
    device_key_id: str
    connected_at_ms: float
    last_seen_ms: float
    accepts_destination: bool = False
    stream_enabled: bool = False
    allow_remote_commands: bool = True
    version: str | None = None
    send_lock: asyncio.Lock = field(default_factory=asyncio.Lock)


@dataclass
class ViewerConn:
    conn_id: str
    ws: WebSocket
    token_hash: str
    vin: str | None
    send_lock: asyncio.Lock = field(default_factory=asyncio.Lock)
    frame_queue: asyncio.Queue[str] = field(default_factory=lambda: asyncio.Queue(maxsize=1))
    control_queue: deque[str] = field(default_factory=lambda: deque(maxlen=MAX_VIEWER_CONTROL_QUEUE))
    notify: asyncio.Event = field(default_factory=asyncio.Event)
    closed: bool = False
    sender_task: asyncio.Task[None] | None = None


def _now_ms() -> float:
    return time.time() * 1000.0


def _set_future_result_safe(fut: asyncio.Future[dict[str, Any]], value: dict[str, Any]) -> None:
    if fut.done():
        return
    try:
        running = asyncio.get_running_loop()
    except RuntimeError:
        running = None
    fut_loop = fut.get_loop()
    if fut_loop is running:
        fut.set_result(value)
    elif not fut_loop.is_closed():
        fut_loop.call_soon_threadsafe(lambda: None if fut.done() else fut.set_result(value))


def _is_max_label(val: Any) -> bool:
    return isinstance(val, str) and val.strip().upper() == "MAX"


def normalize_live_frame(
    raw: dict[str, Any],
    *,
    frame_ts: Any = None,
    fallback_speed_kmh: float | None = None,
) -> dict[str, Any]:
    """Normalize canonical camelCase live_frame fields with strict sentinel & placeholder filtering."""
    ts = _normalize_ts_ms(_pick(raw, "ts", "timestampMs", "timestamp_ms", "utc"))
    if ts is None:
        ts = _normalize_ts_ms(frame_ts)
    if ts is None:
        ts = _now_ms()

    lat = _opt_float(_pick(raw, "lat", "latitude"))
    lon = _opt_float(_pick(raw, "lon", "lng", "longitude"))
    if not is_valid_coordinate(lat, lon):
        lat = lon = None

    speed_kmh = _opt_float(_pick(raw, "speedKmh", "speed_kmh", "speed"))
    if speed_kmh is not None and (speed_kmh < 0.0 or speed_kmh > 350.0):
        speed_kmh = None

    tyre_fl_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreFlBar", "tyre_fl_bar")))
    tyre_fr_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreFrBar", "tyre_fr_bar")))
    tyre_rl_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreRlBar", "tyre_rl_bar")))
    tyre_rr_bar = _sanitize_tyre_bar(_opt_float(_pick(raw, "tyreRrBar", "tyre_rr_bar")))
    tyre_fl_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreFlTempC", "tyre_fl_temp_c")))
    tyre_fr_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreFrTempC", "tyre_fr_temp_c")))
    tyre_rl_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreRlTempC", "tyre_rl_temp_c")))
    tyre_rr_temp_c = _sanitize_tyre_temp_c(_opt_float(_pick(raw, "tyreRrTempC", "tyre_rr_temp_c")))

    tyre_speed = speed_kmh if speed_kmh is not None else fallback_speed_kmh
    if _is_vhal_placeholder_tyres(
        tyre_fl_bar,
        tyre_fr_bar,
        tyre_rl_bar,
        tyre_rr_bar,
        tyre_fl_temp_c,
        tyre_fr_temp_c,
        tyre_rl_temp_c,
        tyre_rr_temp_c,
        speed_kmh=tyre_speed,
    ):
        tyre_fl_bar = tyre_fr_bar = tyre_rl_bar = tyre_rr_bar = None
        tyre_fl_temp_c = tyre_fr_temp_c = tyre_rl_temp_c = tyre_rr_temp_c = None

    power_kw = _opt_float(_pick(raw, "powerKw", "power_kw", "power"))
    voltage_v = _opt_float(_pick(raw, "voltageV", "voltage_v"))
    current_a = _opt_float(_pick(raw, "currentA", "current_a"))
    charging = _strict_flag_01(_pick(raw, "charging", "isCharging", "is_charging"))
    is_dc = _strict_flag_01(_pick(raw, "isDc", "is_dc", "dcfc", "isDcfc"))

    raw_charge_code = _opt_int(_pick(raw, "chargeCode", "charge_code"))
    if raw_charge_code is not None and raw_charge_code in (-128, -1, 255):
        raw_charge_code = None
    charge_code = raw_charge_code
    if charge_code is None and charging is not None:
        charge_code = 10 if (is_dc == 1 and charging == 1) else (1 if charging == 1 else 0)

    charging_power_kw = _opt_float(_pick(raw, "chargingPowerKw", "charging_power_kw"))
    charging_voltage_v = _opt_float(_pick(raw, "chargingVoltageV", "charging_voltage_v"))
    charging_current_a = _opt_float(_pick(raw, "chargingCurrentA", "charging_current_a"))
    if charging == 1:
        if charging_power_kw is None and power_kw is not None:
            charging_power_kw = abs(power_kw)
        if charging_voltage_v is None and voltage_v is not None:
            charging_voltage_v = voltage_v
        if charging_current_a is None and current_a is not None:
            charging_current_a = abs(current_a)
    elif charging == 0:
        charging_power_kw = None
        charging_voltage_v = None
        charging_current_a = None

    ac_current_code = _opt_int_range(_pick(raw, "acCurrentCode", "ac_current_code"), 1, 4)
    raw_limit_a = _opt_int(_pick(raw, "chargeCurrentLimitA", "charge_current_limit_a"))
    charge_current_limit_label = _opt_short_str(_pick(raw, "chargeCurrentLimitLabel", "charge_current_limit_label"), 8)
    if _is_max_label(charge_current_limit_label):
        charge_current_limit_label = "MAX"
    if ac_current_code == 4 or _is_max_label(charge_current_limit_label):
        charge_current_limit_a = None
    else:
        charge_current_limit_a = raw_limit_a if raw_limit_a in AC_CURRENT_VALID_AMPS else None
        if charge_current_limit_a is None and ac_current_code in AC_CURRENT_CODE_TO_AMPS:
            charge_current_limit_a = AC_CURRENT_CODE_TO_AMPS[ac_current_code]
    if charge_current_limit_label is None and ac_current_code in AC_CURRENT_CODE_TO_LABEL:
        charge_current_limit_label = AC_CURRENT_CODE_TO_LABEL[ac_current_code]

    raw_target_soc = _opt_float(_pick(raw, "targetSoc", "target_soc"))
    target_soc = raw_target_soc if raw_target_soc is not None and 0.0 < raw_target_soc <= 100.0 else None

    raw_soc = _opt_float(_pick(raw, "soc"))
    soc = raw_soc if raw_soc is not None and 0.0 <= raw_soc <= 100.0 else None

    raw_heading = _opt_float(_pick(raw, "heading", "bearing"))
    heading = raw_heading if raw_heading is not None and 0.0 <= raw_heading <= 360.0 else None

    raw_sid = _pick(raw, "readySessionId", "ready_session_id")
    ready_session_id = str(raw_sid).strip()[:80] if isinstance(raw_sid, str) and raw_sid.strip() else None

    fields: dict[str, Any] = {
        "ts": ts,
        "lat": lat,
        "lon": lon,
        "heading": heading,
        "altitudeM": _opt_float(_pick(raw, "altitudeM", "altitude_m", "elevationM", "elevation")),
        "speedKmh": speed_kmh,
        "powerKw": power_kw,
        "soc": soc,
        "rangeKm": _opt_float(_pick(raw, "rangeKm", "range_km")),
        "odometerKm": _opt_float(_pick(raw, "odometerKm", "odometer_km", "odometer")),
        "voltageV": voltage_v,
        "currentA": current_a,
        "battTempC": _opt_float(_pick(raw, "battTempC", "batt_temp_c", "batteryTempC")),
        "extTempC": _opt_float(_pick(raw, "extTempC", "outsideTempC", "outside_temp_c")),
        "intTempC": _opt_float(_pick(raw, "intTempC", "insideTempC", "inside_temp_c")),
        "sohPct": _opt_float(_pick(raw, "sohPct", "soh_pct", "soh")),
        "consumedKwh": _opt_float(_pick(raw, "consumedKwh", "consumed_kwh", "tripConsumedKwh")),
        "regenKwh": _opt_float(_pick(raw, "regenKwh", "regen_kwh", "tripRegenKwh")),
        "ready": _strict_flag_01(_pick(raw, "ready", "isReady", "is_ready")),
        "readySessionId": ready_session_id,
        "driveMode": _opt_code_or_label(_pick(raw, "driveMode", "drive_mode"), 24),
        "regenLevel": _opt_code_or_label(_pick(raw, "regenLevel", "regen_level"), 24),
        "gear": _opt_code_or_label(_pick(raw, "gear"), 8),
        "inPark": _strict_flag_01(_pick(raw, "inPark", "in_park")),
        "onePedal": _strict_flag_01(_pick(raw, "onePedal", "one_pedal")),
        "climateOn": _strict_flag_01(_pick(raw, "climateOn", "climate_on")),
        "hvacSetpointC": _opt_float(_pick(raw, "hvacSetpointC", "hvac_setpoint_c")),
        "hvacFanLevel": _opt_int_range(_pick(raw, "hvacFanLevel", "hvac_fan_level"), 0, 10),
        "hvacAcOn": _strict_flag_01(_pick(raw, "hvacAcOn", "hvac_ac_on")),
        "hvacAutoOn": _strict_flag_01(_pick(raw, "hvacAutoOn", "hvac_auto_on")),
        "hvacEcoOn": _strict_flag_01(_pick(raw, "hvacEcoOn", "hvac_eco_on")),
        "hvacLoopMode": _opt_int_range(_pick(raw, "hvacLoopMode", "hvac_loop_mode"), 0, 2),
        "hvacDefrostFront": _strict_flag_01(_pick(raw, "hvacDefrostFront", "hvac_defrost_front")),
        "hvacDefrostRear": _strict_flag_01(_pick(raw, "hvacDefrostRear", "hvac_defrost_rear")),
        "hvacAirFlow": _opt_int_range(_pick(raw, "hvacAirFlow", "hvac_air_flow"), 0, 6),
        "seatHeatLeft": _opt_int_range(_pick(raw, "seatHeatLeft", "seat_heat_left"), 0, 3),
        "seatHeatRight": _opt_int_range(_pick(raw, "seatHeatRight", "seat_heat_right"), 0, 3),
        "steeringHeat": _strict_flag_01(_pick(raw, "steeringHeat", "steering_heat")),
        "batteryHeat": _strict_flag_01(_pick(raw, "batteryHeat", "battery_heat")),
        "charging": charging,
        "isDc": is_dc,
        "chargeCode": charge_code,
        "gunConnected": _strict_flag_01(_pick(raw, "gunConnected", "gun_connected")),
        "targetSoc": target_soc,
        "chargeCurrentLimitA": charge_current_limit_a,
        "acCurrentCode": ac_current_code,
        "chargeCurrentLimitLabel": charge_current_limit_label,
        "chargePortLocked": _strict_flag_01(_pick(raw, "chargePortLocked", "charge_port_locked")),
        "chargingPowerKw": charging_power_kw,
        "chargingVoltageV": charging_voltage_v,
        "chargingCurrentA": charging_current_a,
        "locked": _strict_flag_01(_pick(raw, "locked")),
        "doorsOpen": _opt_int_range(_pick(raw, "doorsOpen", "doors_open"), 0, 4),
        "tyreFlBar": tyre_fl_bar,
        "tyreFrBar": tyre_fr_bar,
        "tyreRlBar": tyre_rl_bar,
        "tyreRrBar": tyre_rr_bar,
        "tyreFlTempC": tyre_fl_temp_c,
        "tyreFrTempC": tyre_fr_temp_c,
        "tyreRlTempC": tyre_rl_temp_c,
        "tyreRrTempC": tyre_rr_temp_c,
    }

    return {k: v for k, v in fields.items() if v is not None}


def merge_vhal_over_sample(
    db_sample: dict[str, Any] | None,
    live_frame: dict[str, Any] | None,
    *,
    mg4_connected: bool,
) -> dict[str, Any] | None:
    """Merge canonical VHAL live_frame over a DB sample while preserving iSmart-only fields."""
    if not isinstance(db_sample, dict) and not isinstance(live_frame, dict):
        return None
    out = copy.deepcopy(db_sample) if isinstance(db_sample, dict) else {}
    raw_out_ts = out.get("sensorTs")
    out_sensor_ts: dict[str, float] = {}
    if isinstance(raw_out_ts, dict):
        for k, v in raw_out_ts.items():
            parsed = _normalize_ts_ms(v)
            if parsed is not None:
                out_sensor_ts[str(k)] = parsed

    if isinstance(live_frame, dict) and live_frame:
        live_ts_default = _normalize_ts_ms(live_frame.get("ts")) or 0.0
        db_ts_default = _normalize_ts_ms(out.get("ts")) or 0.0
        raw_live_ts = live_frame.get("sensorTs") if isinstance(live_frame.get("sensorTs"), dict) else {}
        prev_doors_open = out.get("doorsOpen")

        doors_overridden = False
        for k, v in live_frame.items():
            if k in ("sensorTs", "vin", "source", "ts") or v is None:
                continue
            if k in ISMART_ONLY_FIELDS:
                continue
            if k == "chargeCurrentLimitA" and (
                live_frame.get("acCurrentCode") == 4 or _is_max_label(live_frame.get("chargeCurrentLimitLabel"))
            ) and v == 0:
                continue
            field_live_ts = _normalize_ts_ms(raw_live_ts.get(k)) or live_ts_default
            field_db_ts = out_sensor_ts.get(k, db_ts_default)
            db_val = out.get(k)
            should_override = db_val is None or (
                k in VHAL_PRIORITY_FIELDS and (mg4_connected or field_live_ts >= field_db_ts)
            )
            if should_override:
                out[k] = v
                if field_live_ts > 0:
                    out_sensor_ts[k] = field_live_ts
                if k == "doorsOpen":
                    doors_overridden = True

        if doors_overridden:
            doors_val = out.get("doorsOpen")
            if doors_val == 0:
                out["doorsOpenMask"] = 0
                door_ts = out_sensor_ts.get("doorsOpen", live_ts_default)
                if door_ts > 0:
                    out_sensor_ts["doorsOpenMask"] = door_ts
            elif (
                isinstance(doors_val, (int, float))
                and doors_val > 0
                and (out.get("doorsOpenMask") == 0 or prev_doors_open != doors_val)
            ):
                out["doorsOpenMask"] = None
                out_sensor_ts.pop("doorsOpenMask", None)

        out_is_max = out.get("acCurrentCode") == 4 or _is_max_label(out.get("chargeCurrentLimitLabel"))
        if out_is_max:
            max_ts = max(
                out_sensor_ts.get("acCurrentCode", db_ts_default) if out.get("acCurrentCode") == 4 else 0.0,
                out_sensor_ts.get("chargeCurrentLimitLabel", db_ts_default)
                if _is_max_label(out.get("chargeCurrentLimitLabel"))
                else 0.0,
            )
            lim_ts = out_sensor_ts.get("chargeCurrentLimitA", db_ts_default)
            live_brought_max = (
                live_frame.get("acCurrentCode") == 4 or _is_max_label(live_frame.get("chargeCurrentLimitLabel"))
            ) and live_frame.get("chargeCurrentLimitA") in (None, 0)
            if (mg4_connected and live_brought_max) or max_ts >= lim_ts or out.get("chargeCurrentLimitA") == 0:
                out.pop("chargeCurrentLimitA", None)
                out_sensor_ts.pop("chargeCurrentLimitA", None)

        if out.get("charging") == 0:
            for ck in ("chargingPowerKw", "chargingVoltageV", "chargingCurrentA"):
                out.pop(ck, None)
                out_sensor_ts.pop(ck, None)

        if live_ts_default > db_ts_default:
            out["ts"] = live_ts_default
        if not out.get("vin") and live_frame.get("vin"):
            out["vin"] = str(live_frame["vin"]).upper()
        if not isinstance(db_sample, dict) and live_frame:
            out["source"] = "mg4control"

    if out_sensor_ts:
        out["sensorTs"] = out_sensor_ts
    return out


def frame_to_latest1hz(
    frame: dict[str, Any] | None,
    db_1hz: dict[str, Any] | None,
) -> dict[str, Any] | None:
    """Project a camelCase live_frame into snake_case telemetry_1hz keys preserving trip_id/charge_id."""
    if not isinstance(frame, dict) or not frame:
        return dict(db_1hz) if isinstance(db_1hz, dict) else None
    out = dict(db_1hz) if isinstance(db_1hz, dict) else {"trip_id": None, "charge_id": None}
    if frame.get("vin"):
        out["vin"] = str(frame["vin"]).upper()
    for src_key, dst_key in _FRAME_TO_1HZ_MAP:
        val = frame.get(src_key)
        if val is None:
            continue
        if dst_key == "ts":
            prev_ts = _opt_float(out.get("ts")) or 0.0
            new_ts = _opt_float(val) or 0.0
            out["ts"] = max(prev_ts, new_ts)
        else:
            out[dst_key] = val
    if (
        frame.get("acCurrentCode") == 4 or _is_max_label(frame.get("chargeCurrentLimitLabel"))
    ) and frame.get("chargeCurrentLimitA") in (None, 0):
        out.pop("charge_current_limit_a", None)
    if frame.get("charging") == 0:
        out.pop("charging_power_kw", None)
        out.pop("charging_voltage_v", None)
        out.pop("charging_current_a", None)
    return out


class LiveHub:
    """Bounded single-worker async hub for viewer-driven 1 Hz MG4Control streaming & RPC commands."""

    def __init__(self, *, max_viewers: int = MAX_VIEWERS, stale_ms: float = DEFAULT_STALE_MS) -> None:
        self.max_viewers = max_viewers
        self.stale_ms = stale_ms
        self.cmd_timeout_s = DEFAULT_COMMAND_TIMEOUT_S
        self._vehicles: dict[str, VehicleConn] = {}
        self._viewers: dict[str, ViewerConn] = {}
        self._latest_frames: dict[str, dict[str, Any]] = {}
        self._pending_cmds: dict[str, tuple[str, str, asyncio.Future[dict[str, Any]]]] = {}
        self._state_lock: asyncio.Lock | None = None
        self._state_lock_loop: asyncio.AbstractEventLoop | None = None

    def _get_lock(self) -> asyncio.Lock:
        loop = asyncio.get_running_loop()
        if self._state_lock is None or self._state_lock_loop is not loop:
            self._state_lock = asyncio.Lock()
            self._state_lock_loop = loop
        return self._state_lock

    def _has_viewers_locked(self, vin_up: str) -> bool:
        return any(v.vin is None or v.vin == vin_up for v in self._viewers.values())

    def has_viewers(self, vin: str) -> bool:
        vin_up = vin.strip().upper()
        return self._has_viewers_locked(vin_up)

    def viewer_count(self, vin: str | None = None) -> int:
        if not vin:
            return len(self._viewers)
        vin_up = vin.strip().upper()
        return sum(1 for v in self._viewers.values() if v.vin is None or v.vin == vin_up)

    def is_vehicle_connected(self, vin: str | None, stale_ms: float | None = None) -> bool:
        if not vin:
            return False
        vin_up = vin.strip().upper()
        conn = self._vehicles.get(vin_up)
        if conn is None:
            return False
        limit = self.stale_ms if stale_ms is None else stale_ms
        return (_now_ms() - conn.last_seen_ms) <= limit

    def get_vehicle_last_seen(self, vin: str | None) -> float | None:
        if not vin:
            return None
        conn = self._vehicles.get(vin.strip().upper())
        return conn.last_seen_ms if conn else None

    def get_vehicle_version(self, vin: str | None) -> str | None:
        if not vin:
            return None
        conn = self._vehicles.get(vin.strip().upper())
        return conn.version if conn else None

    def get_latest_frame(self, vin: str | None) -> dict[str, Any] | None:
        if not vin:
            return None
        frame = self._latest_frames.get(vin.strip().upper())
        return copy.deepcopy(frame) if frame is not None else None

    def get_field(self, vin: str | None, field_name: str) -> Any:
        if not vin:
            return None
        frame = self._latest_frames.get(vin.strip().upper())
        if not frame:
            return None
        return frame.get(field_name)

    async def _send_json_locked(
        self,
        ws: WebSocket,
        lock: asyncio.Lock,
        payload: dict[str, Any],
        timeout_s: float,
        *,
        allow_nan: bool = True,
    ) -> bool:
        try:
            text = json.dumps(payload, ensure_ascii=False, separators=(",", ":"), allow_nan=allow_nan)
        except (TypeError, ValueError) as exc:
            logger.debug("WebSocket JSON serialization failed: %s", exc)
            return False
        try:
            async with lock:
                await asyncio.wait_for(ws.send_text(text), timeout=timeout_s)
            return True
        except Exception as exc:
            logger.debug("WebSocket send failed: %s", exc)
            return False

    def _enqueue_viewer_text(
        self,
        viewer: ViewerConn,
        text: str,
        *,
        is_frame: bool,
        clear_frames: bool = False,
    ) -> bool:
        if viewer.closed:
            return False
        if is_frame:
            if viewer.frame_queue.full():
                try:
                    viewer.frame_queue.get_nowait()
                except asyncio.QueueEmpty:
                    pass
            try:
                viewer.frame_queue.put_nowait(text)
            except asyncio.QueueFull:
                return False
        else:
            if clear_frames:
                while not viewer.frame_queue.empty():
                    try:
                        viewer.frame_queue.get_nowait()
                    except asyncio.QueueEmpty:
                        break
            viewer.control_queue.append(text)
        viewer.notify.set()
        return True

    async def _evict_viewer(self, viewer: ViewerConn) -> None:
        viewer.closed = True
        viewer.notify.set()
        async with self._get_lock():
            cur = self._viewers.get(viewer.conn_id)
            if cur is not viewer:
                return
            self._viewers.pop(viewer.conn_id, None)
        await self._sync_stream_states()
        try:
            await asyncio.wait_for(viewer.ws.close(code=1001, reason="slow_viewer"), timeout=1.0)
        except Exception:
            pass

    async def _stop_viewer_task(self, viewer: ViewerConn) -> None:
        viewer.closed = True
        viewer.notify.set()
        task = viewer.sender_task
        viewer.sender_task = None
        if task is not None and not task.done() and task is not asyncio.current_task():
            task.cancel()
            try:
                await asyncio.wait_for(task, timeout=0.5)
            except (asyncio.CancelledError, asyncio.TimeoutError, Exception):
                pass

    async def _viewer_sender_loop(self, viewer: ViewerConn) -> None:
        while not viewer.closed:
            text: str | None = None
            if viewer.control_queue:
                text = viewer.control_queue.popleft()
            else:
                try:
                    text = viewer.frame_queue.get_nowait()
                except asyncio.QueueEmpty:
                    viewer.notify.clear()
                    if viewer.control_queue:
                        text = viewer.control_queue.popleft()
                    else:
                        try:
                            text = viewer.frame_queue.get_nowait()
                        except asyncio.QueueEmpty:
                            await viewer.notify.wait()
                            continue
            if viewer.closed:
                return
            try:
                async with viewer.send_lock:
                    await asyncio.wait_for(viewer.ws.send_text(text), timeout=VIEWER_SEND_TIMEOUT_S)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                if viewer.closed:
                    return
                logger.debug("Evicting slow/dead viewer %s: %s", viewer.conn_id, exc)
                await self._evict_viewer(viewer)
                return

    async def send_viewer_json(
        self,
        conn_id: str,
        payload: dict[str, Any],
        *,
        allow_nan: bool = True,
    ) -> bool:
        viewer = self._viewers.get(conn_id)
        if viewer is None or viewer.closed:
            return False
        try:
            text = json.dumps(payload, ensure_ascii=False, separators=(",", ":"), allow_nan=allow_nan)
        except (TypeError, ValueError) as exc:
            logger.debug("Viewer JSON serialization failed: %s", exc)
            return False
        msg_type = payload.get("type")
        return self._enqueue_viewer_text(
            viewer,
            text,
            is_frame=(msg_type == "live_frame"),
            clear_frames=(msg_type == "status"),
        )

    async def send_vehicle_json(
        self,
        conn: VehicleConn,
        payload: dict[str, Any],
        timeout_s: float = VEHICLE_SEND_TIMEOUT_S,
        *,
        allow_nan: bool = True,
    ) -> bool:
        return await self._send_json_locked(
            conn.ws,
            conn.send_lock,
            payload,
            timeout_s,
            allow_nan=allow_nan,
        )

    async def push_destination(self, vin: str, payload: dict[str, Any]) -> bool:
        conn = self._vehicles.get(vin)
        if not conn or not conn.accepts_destination or not conn.allow_remote_commands:
            return False
        return await self.send_vehicle_json(conn, payload, allow_nan=False)

    async def push_pricing_sync(self, payload: dict[str, Any], vin: str | None = None) -> int:
        vin_up = vin.strip().upper() if isinstance(vin, str) and vin.strip() else None
        async with self._get_lock():
            if vin_up:
                conn = self._vehicles.get(vin_up)
                targets = [conn] if conn is not None else []
            else:
                targets = list(self._vehicles.values())
        if not targets:
            return 0
        msg = {"type": "pricing_sync", **payload}
        sent = 0
        for conn in targets:
            ok = await self.send_vehicle_json(conn, msg, allow_nan=False)
            if ok:
                sent += 1
        return sent

    async def broadcast_pricing_updated(self, payload: dict[str, Any], vin: str | None = None) -> int:
        vin_up = vin.strip().upper() if isinstance(vin, str) and vin.strip() else None
        async with self._get_lock():
            targets = [
                v for v in self._viewers.values()
                if not v.closed and (vin_up is None or v.vin is None or v.vin == vin_up)
            ]
        if not targets:
            return 0
        msg = {"type": "pricing_updated", **payload}
        try:
            text = json.dumps(msg, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
        except (TypeError, ValueError) as exc:
            logger.debug("pricing_updated JSON serialization failed: %s", exc)
            return 0
        sent = 0
        for viewer in targets:
            if self._enqueue_viewer_text(viewer, text, is_frame=False, clear_frames=False):
                sent += 1
        return sent

    async def _push_current_stream_state(self, conn: VehicleConn, *, force: bool = False) -> None:
        async with conn.send_lock:
            async with self._get_lock():
                cur = self._vehicles.get(conn.vin)
                if cur is None or cur.conn_id != conn.conn_id:
                    return
                want = self._has_viewers_locked(conn.vin)
                if not force and want == conn.stream_enabled:
                    return
                prev_enabled = conn.stream_enabled
                conn.stream_enabled = want
            text = json.dumps(
                {"type": "stream", "enabled": want, "hz": 1},
                ensure_ascii=False,
                separators=(",", ":"),
            )
            try:
                await asyncio.wait_for(conn.ws.send_text(text), timeout=VEHICLE_SEND_TIMEOUT_S)
            except Exception as exc:
                logger.debug("WebSocket stream push failed: %s", exc)
                async with self._get_lock():
                    cur = self._vehicles.get(conn.vin)
                    if cur is not None and cur.conn_id == conn.conn_id and conn.stream_enabled == want:
                        conn.stream_enabled = prev_enabled

    async def push_stream_state(self, conn: VehicleConn) -> None:
        await self._push_current_stream_state(conn, force=True)

    async def _sync_stream_states(self) -> None:
        async with self._get_lock():
            conns = list(self._vehicles.values())
        for conn in conns:
            await self._push_current_stream_state(conn, force=False)

    async def register_vehicle(
        self,
        vin: str,
        ws: WebSocket,
        *,
        device_key_id: str,
        version: str | None = None,
        allow_remote_commands: bool = True,
    ) -> VehicleConn:
        vin_up = vin.strip().upper()
        now = _now_ms()
        conn = VehicleConn(
            conn_id=uuid.uuid4().hex,
            ws=ws,
            vin=vin_up,
            device_key_id=device_key_id,
            connected_at_ms=now,
            last_seen_ms=now,
            allow_remote_commands=bool(allow_remote_commands),
            version=_opt_short_str(version, 32),
        )
        old_conn: VehicleConn | None = None
        stale_pending: list[asyncio.Future[dict[str, Any]]] = []
        async with self._get_lock():
            old_conn = self._vehicles.get(vin_up)
            conn.stream_enabled = self._has_viewers_locked(vin_up)
            self._vehicles[vin_up] = conn
            if old_conn is not None:
                for req_id, (pvin, pconn_id, fut) in list(self._pending_cmds.items()):
                    if pvin == vin_up and pconn_id == old_conn.conn_id:
                        self._pending_cmds.pop(req_id, None)
                        stale_pending.append(fut)

        for fut in stale_pending:
            _set_future_result_safe(fut, {"status": "disconnected", "requestId": None})

        if old_conn is not None and old_conn.ws is not ws:
            try:
                await asyncio.wait_for(old_conn.ws.close(code=1000, reason="replaced"), timeout=1.0)
            except Exception:
                pass

        await self.push_stream_state(conn)
        await self._broadcast_status(vin_up)
        return conn

    async def update_vehicle_hello(
        self,
        conn: VehicleConn,
        *,
        version: str | None = None,
        allow_remote_commands: Any = None,
    ) -> None:
        async with self._get_lock():
            cur = self._vehicles.get(conn.vin)
            if cur is None or cur.conn_id != conn.conn_id:
                return
            conn.last_seen_ms = _now_ms()
            if version is not None:
                conn.version = _opt_short_str(version, 32)
            if isinstance(allow_remote_commands, bool):
                conn.allow_remote_commands = allow_remote_commands
        await self._push_current_stream_state(conn, force=True)

    async def touch_vehicle(self, conn: VehicleConn) -> None:
        async with self._get_lock():
            cur = self._vehicles.get(conn.vin)
            if cur is not None and cur.conn_id == conn.conn_id:
                cur.last_seen_ms = _now_ms()

    async def unregister_vehicle(self, vin: str, conn_id: str) -> bool:
        vin_up = vin.strip().upper()
        pending: list[tuple[str, asyncio.Future[dict[str, Any]]]] = []
        async with self._get_lock():
            cur = self._vehicles.get(vin_up)
            if cur is None or cur.conn_id != conn_id:
                return False
            self._vehicles.pop(vin_up, None)
            for req_id, (pvin, _pconn_id, fut) in list(self._pending_cmds.items()):
                if pvin == vin_up:
                    self._pending_cmds.pop(req_id, None)
                    pending.append((req_id, fut))

        for req_id, fut in pending:
            _set_future_result_safe(fut, {"status": "disconnected", "requestId": req_id})
        await self._broadcast_status(vin_up)
        return True

    async def add_viewer(
        self,
        ws: WebSocket,
        *,
        token_hash: str,
        vin: str | None = None,
    ) -> ViewerConn | None:
        clean_vin = vin.strip().upper() if vin and vin.strip() else None
        viewer = ViewerConn(
            conn_id=uuid.uuid4().hex,
            ws=ws,
            token_hash=token_hash,
            vin=clean_vin,
        )
        async with self._get_lock():
            if len(self._viewers) >= self.max_viewers:
                return None
            self._viewers[viewer.conn_id] = viewer
            viewer.sender_task = asyncio.create_task(
                self._viewer_sender_loop(viewer),
                name=f"mgt-viewer-{viewer.conn_id[:8]}",
            )
        await self._sync_stream_states()
        return viewer

    async def update_viewer_vin(self, conn_id: str, vin: str | None) -> bool:
        clean_vin = vin.strip().upper() if vin and vin.strip() else None
        async with self._get_lock():
            viewer = self._viewers.get(conn_id)
            if viewer is None:
                return False
            viewer.vin = clean_vin
        await self._sync_stream_states()
        return True

    async def remove_viewer(self, conn_id: str) -> None:
        async with self._get_lock():
            removed = self._viewers.pop(conn_id, None)
        if removed is not None:
            removed.closed = True
            removed.notify.set()
            await self._sync_stream_states()
            await self._stop_viewer_task(removed)

    async def _merge_and_store_frame(
        self,
        vin_up: str,
        raw: dict[str, Any],
        *,
        frame_ts: Any = None,
        conn_id: str | None = None,
    ) -> tuple[float, dict[str, Any]]:
        raw_sensor_ts = raw.get("sensorTs") if isinstance(raw.get("sensorTs"), dict) else {}
        async with self._get_lock():
            conn = self._vehicles.get(vin_up)
            now = _now_ms()
            if conn is not None and (conn_id is None or conn.conn_id == conn_id):
                conn.last_seen_ms = now

            prev = self._latest_frames.get(vin_up)
            # Do not suppress placeholder tyre filtering using a stale moving speed.
            normalized = normalize_live_frame(raw, frame_ts=frame_ts, fallback_speed_kmh=None)
            ts = float(normalized["ts"])

            merged = copy.deepcopy(prev) if isinstance(prev, dict) else {"vin": vin_up, "sensorTs": {}}
            sensor_ts: dict[str, float] = (
                dict(merged["sensorTs"]) if isinstance(merged.get("sensorTs"), dict) else {}
            )
            merged["vin"] = vin_up

            accepted_keys: set[str] = set()
            for key, value in normalized.items():
                if key == "ts" or value is None:
                    continue
                if key in ISMART_ONLY_FIELDS:
                    continue
                field_ts = _normalize_ts_ms(raw_sensor_ts.get(key))
                if field_ts is None or not math.isfinite(field_ts):
                    field_ts = ts
                prev_field_ts = sensor_ts.get(key)
                if prev_field_ts is not None and field_ts < prev_field_ts:
                    continue
                merged[key] = value
                sensor_ts[key] = field_ts
                accepted_keys.add(key)

            incoming_max_accepted = (
                (
                    "acCurrentCode" in accepted_keys
                    and normalized.get("acCurrentCode") == 4
                )
                or (
                    "chargeCurrentLimitLabel" in accepted_keys
                    and _is_max_label(normalized.get("chargeCurrentLimitLabel"))
                )
            )
            merged_is_max = (
                merged.get("acCurrentCode") == 4
                or _is_max_label(merged.get("chargeCurrentLimitLabel"))
            )
            if incoming_max_accepted and normalized.get("chargeCurrentLimitA") is None:
                merged.pop("chargeCurrentLimitA", None)
                sensor_ts.pop("chargeCurrentLimitA", None)
            elif merged_is_max:
                ac_ts = sensor_ts.get("acCurrentCode") if merged.get("acCurrentCode") == 4 else None
                lbl_ts = (
                    sensor_ts.get("chargeCurrentLimitLabel")
                    if _is_max_label(merged.get("chargeCurrentLimitLabel"))
                    else None
                )
                ts_candidates = [t for t in (ac_ts, lbl_ts) if t is not None]
                max_ts = max(ts_candidates) if ts_candidates else None
                if max_ts is not None and "chargeCurrentLimitA" in accepted_keys:
                    if sensor_ts.get("chargeCurrentLimitA", 0.0) <= max_ts:
                        merged.pop("chargeCurrentLimitA", None)
                        sensor_ts.pop("chargeCurrentLimitA", None)

            if "charging" in accepted_keys and merged.get("charging") == 0:
                for ck in ("chargingPowerKw", "chargingVoltageV", "chargingCurrentA"):
                    merged.pop(ck, None)
                    sensor_ts.pop(ck, None)
            elif merged.get("charging") == 0:
                chg_ts = sensor_ts.get("charging")
                if chg_ts is not None:
                    for ck in ("chargingPowerKw", "chargingVoltageV", "chargingCurrentA"):
                        if ck in accepted_keys and sensor_ts.get(ck, 0.0) <= chg_ts:
                            merged.pop(ck, None)
                            sensor_ts.pop(ck, None)

            prev_ts = _opt_float(merged.get("ts")) or 0.0
            merged["ts"] = max(prev_ts, ts)
            merged["sensorTs"] = sensor_ts
            self._latest_frames[vin_up] = merged
            return float(merged["ts"]), copy.deepcopy(merged)

    async def on_live_frame(
        self,
        vin: str,
        raw: dict[str, Any],
        *,
        frame_ts: Any = None,
        conn_id: str | None = None,
    ) -> dict[str, Any]:
        vin_up = vin.strip().upper()
        ts, merged = await self._merge_and_store_frame(vin_up, raw, frame_ts=frame_ts, conn_id=conn_id)
        await self._broadcast_live_frame(vin_up, ts, merged)
        return merged

    async def _broadcast_to_viewers(self, vin_up: str, payload: dict[str, Any]) -> None:
        async with self._get_lock():
            targets = [v for v in self._viewers.values() if not v.closed and (v.vin is None or v.vin == vin_up)]
        if not targets:
            return
        try:
            text = json.dumps(payload, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
        except (TypeError, ValueError) as exc:
            logger.debug("Broadcast JSON serialization failed: %s", exc)
            return
        msg_type = payload.get("type")
        is_frame = msg_type == "live_frame"
        clear_frames = msg_type == "status"
        for viewer in targets:
            self._enqueue_viewer_text(viewer, text, is_frame=is_frame, clear_frames=clear_frames)

    async def _broadcast_live_frame(self, vin_up: str, ts: float, merged: dict[str, Any]) -> None:
        payload = {
            "type": "live_frame",
            "vin": vin_up,
            "ts": ts,
            "mg4controlConnected": self.is_vehicle_connected(vin_up),
            "data": merged,
        }
        await self._broadcast_to_viewers(vin_up, payload)

    async def _broadcast_status(self, vin_up: str) -> None:
        connected = self.is_vehicle_connected(vin_up)
        last_seen = self.get_vehicle_last_seen(vin_up)
        frame = self.get_latest_frame(vin_up)
        if last_seen is None and frame is not None:
            last_seen = _opt_float(frame.get("ts"))
        payload = {
            "type": "status",
            "vin": vin_up,
            "mg4controlConnected": connected,
            "mg4controlLive": connected,
            "lastSeenAt": last_seen,
            "data": frame,
        }
        await self._broadcast_to_viewers(vin_up, payload)

    async def send_vehicle_command(
        self,
        vin: str,
        command: str,
        params: dict[str, Any] | None = None,
        timeout_s: float | None = None,
    ) -> dict[str, Any]:
        vin_up = vin.strip().upper()
        req_id = uuid.uuid4().hex
        if timeout_s is not None:
            eff_timeout = float(timeout_s)
        elif command == "heated_seats" and self.cmd_timeout_s == DEFAULT_COMMAND_TIMEOUT_S:
            eff_timeout = HEATED_SEATS_COMMAND_TIMEOUT_S
        else:
            eff_timeout = self.cmd_timeout_s
        loop = asyncio.get_running_loop()

        async with self._get_lock():
            conn = self._vehicles.get(vin_up)
            if conn is None or (_now_ms() - conn.last_seen_ms) > self.stale_ms:
                return {"status": "not_connected", "requestId": req_id}
            fut: asyncio.Future[dict[str, Any]] = loop.create_future()
            self._pending_cmds[req_id] = (vin_up, conn.conn_id, fut)

        envelope = {
            "type": "command",
            "requestId": req_id,
            "vin": vin_up,
            "command": command,
            "params": params or {},
        }
        sent = await self.send_vehicle_json(conn, envelope, timeout_s=min(2.0, eff_timeout))
        if not sent:
            async with self._get_lock():
                self._pending_cmds.pop(req_id, None)
            return {"status": "disconnected", "requestId": req_id}

        try:
            res = await asyncio.wait_for(fut, timeout=eff_timeout)
            return res
        except asyncio.TimeoutError:
            async with self._get_lock():
                self._pending_cmds.pop(req_id, None)
            return {"status": "timeout", "requestId": req_id}

    async def resolve_command_result(
        self,
        vin: str,
        msg: dict[str, Any],
        *,
        conn_id: str | None = None,
    ) -> bool:
        vin_up = vin.strip().upper()
        req_id = str(msg.get("requestId") or "").strip()
        msg_vin = str(msg.get("vin") or vin_up).strip().upper()
        if msg_vin != vin_up:
            logger.warning("Ignoring command_result with mismatched VIN (%s != %s)", msg_vin, vin_up)
            return False
        if not req_id:
            return False

        async with self._get_lock():
            entry = self._pending_cmds.get(req_id)
            if entry is None:
                return False
            expected_vin, expected_conn_id, fut = entry
            if expected_vin != vin_up:
                logger.warning("Ignoring command_result for requestId=%s with wrong VIN %s", req_id, vin_up)
                return False
            if conn_id is not None and expected_conn_id != conn_id:
                logger.warning("Ignoring command_result for requestId=%s from stale conn %s", req_id, conn_id)
                return False
            conn = self._vehicles.get(vin_up)
            if conn is not None and conn.conn_id == expected_conn_id:
                conn.last_seen_ms = _now_ms()
            self._pending_cmds.pop(req_id, None)

        raw_live_state = msg.get("liveState")
        merged_state: dict[str, Any] | None = None
        if isinstance(raw_live_state, dict) and raw_live_state:
            merged_state = await self.on_live_frame(
                vin_up,
                raw_live_state,
                frame_ts=msg.get("ts"),
                conn_id=expected_conn_id,
            )

        raw_status = str(msg.get("status") or "").strip().lower()
        if raw_status not in ("ok", "rejected", "error"):
            raw_status = "error"

        outcome: dict[str, Any] = {
            "status": raw_status,
            "requestId": req_id,
            "verified": bool(msg.get("verified", raw_status == "ok")),
            "reason": str(msg["reason"]).strip() if msg.get("reason") is not None else None,
            "message": str(msg["message"]).strip() if msg.get("message") is not None else None,
            "liveState": merged_state,
        }
        _set_future_result_safe(fut, outcome)
        return True

    async def disconnect_device_key(self, key_id: str) -> int:
        to_close: list[VehicleConn] = []
        pending: list[tuple[str, asyncio.Future[dict[str, Any]]]] = []
        async with self._get_lock():
            for vin_up, conn in list(self._vehicles.items()):
                if conn.device_key_id == key_id:
                    self._vehicles.pop(vin_up, None)
                    to_close.append(conn)
                    for req_id, (pvin, _pconn_id, fut) in list(self._pending_cmds.items()):
                        if pvin == vin_up:
                            self._pending_cmds.pop(req_id, None)
                            pending.append((req_id, fut))

        for req_id, fut in pending:
            _set_future_result_safe(fut, {"status": "disconnected", "requestId": req_id})

        for conn in to_close:
            try:
                await asyncio.wait_for(conn.ws.close(code=4401, reason="device_key_revoked"), timeout=1.0)
            except Exception:
                pass
            await self._broadcast_status(conn.vin)
        return len(to_close)

    async def disconnect_session(self, token_hash: str) -> int:
        to_close: list[ViewerConn] = []
        async with self._get_lock():
            for conn_id, viewer in list(self._viewers.items()):
                if viewer.token_hash == token_hash:
                    self._viewers.pop(conn_id, None)
                    viewer.closed = True
                    viewer.notify.set()
                    to_close.append(viewer)

        if to_close:
            await self._sync_stream_states()
        for viewer in to_close:
            await self._stop_viewer_task(viewer)
            try:
                await asyncio.wait_for(viewer.ws.close(code=4401, reason="session_revoked"), timeout=1.0)
            except Exception:
                pass
        return len(to_close)

    async def close_all(self) -> None:
        async with self._get_lock():
            vehicles = list(self._vehicles.values())
            viewers = list(self._viewers.values())
            pending = [(req_id, fut) for req_id, (_vin, _cid, fut) in self._pending_cmds.items()]
            self._vehicles.clear()
            self._viewers.clear()
            self._pending_cmds.clear()

        for viewer in viewers:
            viewer.closed = True
            viewer.notify.set()

        for req_id, fut in pending:
            _set_future_result_safe(fut, {"status": "disconnected", "requestId": req_id})

        for conn in vehicles:
            try:
                await asyncio.wait_for(conn.ws.close(code=1001, reason="server_shutdown"), timeout=1.0)
            except Exception:
                pass
        for viewer in viewers:
            await self._stop_viewer_task(viewer)
            try:
                await asyncio.wait_for(viewer.ws.close(code=1001, reason="server_shutdown"), timeout=1.0)
            except Exception:
                pass
