from __future__ import annotations

import asyncio
import gzip
import json
import logging
import math
import re
import time
import zlib
from urllib.parse import urlsplit
from uuid import uuid4
from collections import defaultdict, deque
from contextlib import asynccontextmanager
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any, AsyncIterator
from zoneinfo import ZoneInfo

from fastapi import Depends, FastAPI, Header, HTTPException, Query, Request, Response, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, JSONResponse, PlainTextResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

from .config import ServerConfig, load_config
from .cost import (
    apply_charge_cost,
    charge_override_dict,
    compute_weighted_energy_price,
    get_tariffs,
    get_tariffs_meta,
    recalculate_weighted_trips,
    sync_pricing_from_device,
)
from .db import Database
from .live_hub import (
    DEFAULT_COMMAND_TIMEOUT_S,
    HEATED_SEATS_COMMAND_TIMEOUT_S,
    MAX_VEHICLE_FRAME_BYTES,
    MAX_VIEWER_FRAME_BYTES,
    LiveHub,
    frame_to_latest1hz,
    merge_vhal_over_sample,
)
from .poller import AdaptivePoller
from .saic.client import SaicClient, SaicError
from .saic.regions import REGIONS
from .security import SecretBox, load_or_create_secret_key, sha256_token
from .telemetry import (
    _charge_dict,
    _trip_dict,
    build_charge_comparison,
    build_health_report,
    export_charge_csv,
    export_trip_csv,
    export_trip_gpx,
    get_charge_detail,
    get_trip_detail,
    _is_legacy_batt_temp_version,
    ingest_batch,
    reconcile_fragmented_sessions,
    sanitize_mislabelled_batt_temp,
    sanitize_vhal_placeholder_tyres,
)

logger = logging.getLogger("mgtakip.api")

MAX_COMPRESSED_BODY_BYTES = 5 * 1024 * 1024  # 5 MiB
MAX_DECOMPRESSED_BODY_BYTES = 10 * 1024 * 1024  # 10 MiB
BACKUP_FILENAME_RE = re.compile(r"^mgtakip-\d{8}-\d{6}\.sqlite\.gz$")
SAFE_ID_RE = re.compile(r"[^a-zA-Z0-9._-]+")
LOGIN_WINDOW_SEC = 600.0
LOGIN_MAX_FAILS = 15

MG4CONTROL_COMMANDS: frozenset[str] = frozenset(
    {
        "climate_on",
        "climate_off",
        "defrost",
        "heated_seats",
        "steering_wheel_heat",
        "battery_heat_on",
        "battery_heat_off",
        "target_soc",
        "charge_current",
        "charge_start",
        "charge_stop",
    }
)
_AC_CODE_TO_AMPS: dict[int, int] = {1: 6, 2: 8, 3: 16, 4: 0}
_AC_AMPS_TO_CODE: dict[int, int] = {6: 1, 8: 2, 16: 3, 0: 4}

WEB_DIR = Path(__file__).resolve().parent / "web"


class LoginRequest(BaseModel):
    email: str = Field(min_length=1, max_length=200)
    password: str = Field(min_length=1, max_length=300)
    name: str | None = Field(default="MG Takip", max_length=80)


class ActionRequest(BaseModel):
    action: str = Field(min_length=1, max_length=40)
    payload: dict[str, Any] = Field(default_factory=dict)


class ChargeCostPatch(BaseModel):
    costTry: float | None = Field(default=None, ge=0)
    unitPriceTry: float | None = Field(default=None, ge=0)
    currency: str | None = Field(default="TRY", max_length=8)


class VehiclePatch(BaseModel):
    name: str | None = Field(default=None, max_length=40)


class SettingsPatch(BaseModel):
    acPriceTry: float | None = Field(default=None, ge=0, le=500)
    dcPriceTry: float | None = Field(default=None, ge=0, le=500)
    pollIdleMin: int | None = Field(default=None, ge=5, le=720)
    pollNightMin: int | None = Field(default=None, ge=15, le=1440)
    pollChargingMin: int | None = Field(default=None, ge=2, le=60)
    mg4controlActiveWindowMin: int | None = Field(default=None, ge=1, le=60)
    minTripDistanceKm: float | None = Field(default=None, ge=0.0, le=50.0)
    dataPaused: bool | None = None
    savedPlaces: list[dict[str, Any]] | None = None


class IsmartConfigRequest(BaseModel):
    region: str = Field(default="TR", max_length=8)
    username: str = Field(min_length=1, max_length=200)
    password: str = Field(min_length=1, max_length=300)
    usernameIsEmail: bool = True
    phoneCountryCode: str | None = Field(default=None, max_length=12)


class DeviceKeyCreateRequest(BaseModel):
    label: str = Field(default="MG4Control", min_length=1, max_length=80)
    vin: str | None = Field(default=None, max_length=32)


def _safe_filename_part(value: str) -> str:
    return SAFE_ID_RE.sub("_", value)[:64] or "export"


def _decompress_gzip_limited(raw: bytes, max_bytes: int) -> bytes:
    decompressor = zlib.decompressobj(16 + zlib.MAX_WBITS)
    chunks: list[bytes] = []
    total = 0
    mv = memoryview(raw)
    step = 65536
    try:
        for offset in range(0, len(mv), step):
            out = decompressor.decompress(mv[offset : offset + step], max_length=max_bytes + 1 - total)
            total += len(out)
            if total > max_bytes:
                raise HTTPException(status_code=413, detail="Decompressed payload exceeds 10 MB limit")
            chunks.append(out)
            while decompressor.unconsumed_tail:
                out = decompressor.decompress(decompressor.unconsumed_tail, max_length=max_bytes + 1 - total)
                total += len(out)
                if total > max_bytes:
                    raise HTTPException(status_code=413, detail="Decompressed payload exceeds 10 MB limit")
                chunks.append(out)
        tail = decompressor.flush()
        total += len(tail)
        if total > max_bytes:
            raise HTTPException(status_code=413, detail="Decompressed payload exceeds 10 MB limit")
        chunks.append(tail)
        if not decompressor.eof:
            raise HTTPException(status_code=400, detail="Truncated gzip payload")
    except HTTPException:
        raise
    except (zlib.error, gzip.BadGzipFile, OSError) as exc:
        raise HTTPException(status_code=400, detail=f"Invalid gzip payload: {exc}") from exc
    return b"".join(chunks)


async def _read_json_maybe_gzip(request: Request) -> dict[str, Any]:
    content_length = request.headers.get("content-length")
    if content_length:
        try:
            if int(content_length) > MAX_DECOMPRESSED_BODY_BYTES:
                raise HTTPException(status_code=413, detail="Request payload too large")
        except ValueError:
            pass

    raw = await request.body()
    encoding = (request.headers.get("content-encoding") or "").lower()
    is_gzip = "gzip" in encoding or (len(raw) >= 2 and raw[0] == 0x1F and raw[1] == 0x8B)
    if is_gzip:
        if len(raw) > MAX_COMPRESSED_BODY_BYTES:
            raise HTTPException(status_code=413, detail="Compressed payload exceeds 5 MB limit")
        raw = _decompress_gzip_limited(raw, MAX_DECOMPRESSED_BODY_BYTES)
    elif len(raw) > MAX_DECOMPRESSED_BODY_BYTES:
        raise HTTPException(status_code=413, detail="Request payload exceeds 10 MB limit")

    if not raw.strip():
        return {}
    try:
        parsed = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise HTTPException(status_code=400, detail=f"Invalid JSON payload: {exc}") from exc
    if not isinstance(parsed, dict):
        raise HTTPException(status_code=400, detail="JSON root must be an object")
    return parsed


def _sanitize_saved_places(raw: Any) -> list[dict[str, Any]]:
    if not isinstance(raw, list):
        return []
    out: list[dict[str, Any]] = []
    for item in raw[:50]:
        if not isinstance(item, dict):
            continue
        name = str(item.get("name") or "").strip()[:40]
        if not name:
            continue
        try:
            lat = float(item.get("lat"))
            lon = float(item.get("lon"))
        except (TypeError, ValueError):
            continue
        if not (math.isfinite(lat) and math.isfinite(lon) and -90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0):
            continue
        try:
            radius_m = float(item.get("radiusM") if item.get("radiusM") is not None else 150.0)
        except (TypeError, ValueError):
            radius_m = 150.0
        if not math.isfinite(radius_m):
            radius_m = 150.0
        radius_m = max(50.0, min(5000.0, radius_m))
        place_id = str(item.get("id") or f"place_{len(out) + 1}").strip()[:64] or f"place_{len(out) + 1}"
        icon = str(item.get("icon") or "mappin").strip()[:32] or "mappin"
        out.append(
            {
                "id": place_id,
                "name": name,
                "lat": round(lat, 6),
                "lon": round(lon, 6),
                "radiusM": round(radius_m, 1),
                "icon": icon,
            }
        )
    return out


def _get_settings_dict(db: Database, cfg: ServerConfig) -> dict[str, Any]:
    stored = db.get_json_kv("server.settings") or {}
    tariffs = get_tariffs(db, cfg)
    poll_idle_raw = stored.get("pollIdleMin")
    poll_night_raw = stored.get("pollNightMin")
    mg4_win_raw = stored.get("mg4controlActiveWindowMin")
    min_trip_raw = stored.get("minTripDistanceKm")
    min_trip_km = (
        max(0.0, min(50.0, float(min_trip_raw)))
        if min_trip_raw is not None
        else max(0.0, min(50.0, float(cfg.min_trip_distance_km)))
    )
    return {
        "acPriceTry": tariffs["acPriceTry"],
        "dcPriceTry": tariffs["dcPriceTry"],
        "pollIdleMin": max(5, int(poll_idle_raw if poll_idle_raw is not None else cfg.poll_idle_min)),
        "pollNightMin": max(15, int(poll_night_raw if poll_night_raw is not None else cfg.poll_night_min)),
        "pollChargingMin": max(
            2,
            min(60, int(stored["pollChargingMin"] if stored.get("pollChargingMin") is not None else cfg.poll_charging_min)),
        ),
        "mg4controlActiveWindowMin": max(
            1, int(mg4_win_raw if mg4_win_raw is not None else cfg.mg4control_active_window_min)
        ),
        "minTripDistanceKm": min_trip_km,
        "dataPaused": bool(stored.get("dataPaused", False)),
        "savedPlaces": _sanitize_saved_places(stored.get("savedPlaces")),
        "timezone": cfg.timezone,
        "domain": cfg.domain,
        "backupRetainCount": cfg.backup_retain_count,
    }


def _resolve_min_trip_km(
    db: Database,
    cfg: ServerConfig,
    override: float | None = None,
    include_short: bool = False,
) -> float:
    if include_short:
        return 0.0
    if override is not None:
        return max(0.0, min(50.0, float(override)))
    return float(_get_settings_dict(db, cfg)["minTripDistanceKm"])


class Destination(BaseModel):
    url: str = Field(min_length=1, max_length=4096)


def _map_link(url: str) -> bool:
    try:
        parsed = urlsplit(url)
        if (parsed.scheme != "https" or parsed.username is not None or parsed.port is not None
                or any(c.isspace() or ord(c) < 32 for c in url) or "\\" in url):
            return False
        host = parsed.netloc.lower()
        if host in {"maps.apple.com", "maps.app.goo.gl", "maps.google.com", "maps.google.com.tr",
                    "maps.yandex.com", "maps.yandex.ru", "maps.yandex.com.tr"}:
            return bool(parsed.path.strip("/") or parsed.query)
        if host in {"yandex.com", "yandex.com.tr", "yandex.ru", "yandex.tr", "yandex.eu",
                    "yandex.kz", "yandex.by", "yandex.az", "ya.ru"}:
            return parsed.path.startswith(("/maps/", "/navi/", "/profile/")) or (
                parsed.path in {"/maps", "/navi"} and bool(parsed.query))
        if host in {"google.com", "www.google.com", "www.google.com.tr", "google.com.tr", "goo.gl"}:
            return parsed.path == "/maps" or parsed.path.startswith("/maps/")
    except ValueError:
        return False
    return False


async def _deliver_destination(db: Database, hub: LiveHub, vin: str) -> None:
    db.execute("DELETE FROM pending_destinations WHERE expires_at <= ?", (int(time.time()),))
    row = db.query_one("SELECT * FROM pending_destinations WHERE vin = ?", (vin,))
    if row:
        await hub.push_destination(vin, {"type": "destination", "id": row["request_id"],
                                         "url": row["url"], "vin": vin})


def _resolve_vin(db: Database, requested_vin: str | None) -> str | None:
    if requested_vin and requested_vin.strip():
        return requested_vin.strip().upper()
    vehicles = db.list_vehicles()
    if vehicles:
        return vehicles[0]["vin"]
    return None


def _resolve_locked_cached_doors(sample: dict[str, Any] | None) -> dict[str, Any] | None:
    if not isinstance(sample, dict):
        return sample
    if sample.get("source") == "cached" and sample.get("locked") == 1 and sample.get("doorsOpen") is None:
        out = dict(sample)
        out["doorsOpen"] = 0
        out["doorsOpenMask"] = 0
        return out
    return sample


def _parse_bool_flag(val: Any, *, default: bool = False) -> bool:
    if val is None:
        return default
    if isinstance(val, bool):
        return val
    if isinstance(val, (int, float)):
        return float(val) != 0.0
    text = str(val).strip().lower()
    if text in ("1", "true", "yes", "on"):
        return True
    if text in ("0", "false", "no", "off"):
        return False
    return default


def _parse_finite_float(val: Any) -> float | None:
    if val is None or isinstance(val, bool):
        return None
    try:
        f = float(val)
    except (TypeError, ValueError, OverflowError):
        return None
    return f if math.isfinite(f) else None


def _is_blank_param(val: Any) -> bool:
    return val is None or (isinstance(val, str) and val.strip() == "")


def _parse_clamped_temp(payload: dict[str, Any]) -> int | None:
    raw = payload.get("temperatureC")
    if _is_blank_param(raw):
        raw = payload.get("temperature")
    if _is_blank_param(raw):
        return None
    f = _parse_finite_float(raw)
    if f is None:
        return None
    return min(33, max(17, int(round(f))))


def _parse_ac_current_amps(raw: Any) -> int | None:
    if isinstance(raw, bool) or _is_blank_param(raw):
        return None
    if isinstance(raw, str):
        norm = re.sub(r"\s+", "", raw.strip().upper())
        if norm == "MAX":
            return 0
        if norm in ("0A", "6A", "8A", "16A"):
            return int(norm[:-1])
        f = _parse_finite_float(norm)
    else:
        f = _parse_finite_float(raw)
    if f is None:
        return None
    rounded = int(round(f))
    if abs(f - rounded) > 1e-6:
        return None
    return rounded if rounded in _AC_AMPS_TO_CODE else None


def _parse_ac_current_code(raw: Any) -> int | None:
    if isinstance(raw, bool) or _is_blank_param(raw):
        return None
    f = _parse_finite_float(raw)
    if f is None:
        return None
    rounded = int(round(f))
    if abs(f - rounded) > 1e-6:
        return None
    return rounded if rounded in _AC_CODE_TO_AMPS else None


def _validate_and_normalize_command_payload(
    command: str,
    raw_payload: dict[str, Any],
) -> tuple[dict[str, Any], dict[str, Any], str | None]:
    """Return (ws_params, ismart_payload, error_msg), stripping invalid params and catching conflicts."""
    ismart_payload = dict(raw_payload)
    ws_params: dict[str, Any] = {}
    error_msg: str | None = None

    if command in ("climate_on", "defrost"):
        raw_tc = raw_payload.get("temperatureC")
        raw_t = raw_payload.get("temperature")
        if raw_tc is not None and _is_blank_param(raw_tc):
            ismart_payload.pop("temperatureC", None)
        if raw_t is not None and _is_blank_param(raw_t):
            ismart_payload.pop("temperature", None)
        raw_temp = raw_tc if not _is_blank_param(raw_tc) else raw_t
        if not _is_blank_param(raw_temp):
            temp = _parse_clamped_temp(raw_payload)
            if temp is None:
                ismart_payload.pop("temperature", None)
                ismart_payload.pop("temperatureC", None)
                error_msg = "Geçersiz sıcaklık değeri."
            else:
                ws_params["temperatureC"] = temp
                ismart_payload["temperature"] = temp
                if command == "climate_on":
                    ismart_payload["temperatureC"] = temp
        if command == "defrost":
            ws_params["on"] = _parse_bool_flag(raw_payload.get("on"), default=True)
            ws_params["rear"] = _parse_bool_flag(raw_payload.get("rear"), default=False)
    elif command in ("heated_seats", "heated_seats_rear"):
        raw_left = raw_payload.get("seatLeft")
        raw_right = raw_payload.get("seatRight")
        if not _is_blank_param(raw_left):
            if isinstance(raw_left, bool):
                left = 3 if raw_left else 0
            else:
                f_left = _parse_finite_float(raw_left)
                if f_left is None or abs(f_left - round(f_left)) > 1e-6:
                    ismart_payload.pop("seatLeft", None)
                    error_msg = "Geçersiz koltuk ısıtma değeri."
                    left = 0
                else:
                    left = min(3, max(0, int(round(f_left))))
        else:
            if isinstance(raw_left, str):
                ismart_payload.pop("seatLeft", None)
            left = 0
        if not _is_blank_param(raw_right):
            if isinstance(raw_right, bool):
                right = 3 if raw_right else 0
            else:
                f_right = _parse_finite_float(raw_right)
                if f_right is None or abs(f_right - round(f_right)) > 1e-6:
                    ismart_payload.pop("seatRight", None)
                    error_msg = "Geçersiz koltuk ısıtma değeri."
                    right = 0
                else:
                    right = min(3, max(0, int(round(f_right))))
        else:
            if isinstance(raw_right, str):
                ismart_payload.pop("seatRight", None)
            right = 0
        if error_msg is None:
            ws_params["seatLeft"] = left
            ws_params["seatRight"] = right
            ismart_payload["seatLeft"] = left
            ismart_payload["seatRight"] = right
    elif command == "steering_wheel_heat":
        raw_sw = raw_payload.get("steeringHeat")
        if _is_blank_param(raw_sw):
            if isinstance(raw_sw, str):
                ismart_payload.pop("steeringHeat", None)
            raw_sw = raw_payload.get("seatLeft")
        sw_on: int | None = None
        if isinstance(raw_sw, bool):
            sw_on = 1 if raw_sw else 0
        elif _is_blank_param(raw_sw):
            if isinstance(raw_sw, str):
                ismart_payload.pop("seatLeft", None)
            sw_on = 0
        elif isinstance(raw_sw, str) and raw_sw.strip().lower() in ("true", "yes", "on"):
            sw_on = 1
        elif isinstance(raw_sw, str) and raw_sw.strip().lower() in ("false", "no", "off"):
            sw_on = 0
        else:
            f_sw = _parse_finite_float(raw_sw)
            if f_sw is not None:
                sw_on = 1 if f_sw > 0 else 0
            else:
                ismart_payload.pop("steeringHeat", None)
                ismart_payload.pop("seatLeft", None)
                error_msg = "Geçersiz direksiyon ısıtma değeri."
        if error_msg is None and sw_on is not None:
            ws_params["steeringHeat"] = sw_on
            ismart_payload["steeringHeat"] = sw_on
    elif command == "target_soc":
        raw_soc = raw_payload.get("targetSoc")
        if raw_soc is not None and _is_blank_param(raw_soc):
            ismart_payload.pop("targetSoc", None)
            error_msg = "Geçersiz hedef şarj yüzdesi."
        elif not _is_blank_param(raw_soc):
            f_soc = _parse_finite_float(raw_soc)
            if f_soc is None:
                ismart_payload.pop("targetSoc", None)
                error_msg = "Geçersiz hedef şarj yüzdesi."
            else:
                soc_val = int(round(f_soc))
                ws_params["targetSoc"] = soc_val
                ismart_payload["targetSoc"] = soc_val
    elif command == "charge_current":
        raw_amps = raw_payload.get("currentLimitA")
        raw_code = raw_payload.get("acCurrentCode")
        amps_val: int | None = None
        code_val: int | None = None
        if raw_amps is not None and _is_blank_param(raw_amps):
            ismart_payload.pop("currentLimitA", None)
        elif not _is_blank_param(raw_amps):
            amps_val = _parse_ac_current_amps(raw_amps)
            if amps_val is None:
                ismart_payload.pop("currentLimitA", None)
                ismart_payload.pop("acCurrentCode", None)
                error_msg = "Geçersiz şarj akımı değeri (6A, 8A, 16A veya MAX)."
        if raw_code is not None and _is_blank_param(raw_code):
            ismart_payload.pop("acCurrentCode", None)
        elif not _is_blank_param(raw_code):
            code_val = _parse_ac_current_code(raw_code)
            if code_val is None:
                ismart_payload.pop("currentLimitA", None)
                ismart_payload.pop("acCurrentCode", None)
                error_msg = "Geçersiz AC şarj akım kodu (1–4)."
        if (
            error_msg is None
            and amps_val is None
            and code_val is None
            and (isinstance(raw_amps, str) or isinstance(raw_code, str))
        ):
            error_msg = "Geçersiz şarj akımı değeri (6A, 8A, 16A veya MAX)."
        if error_msg is None and amps_val is not None and code_val is not None:
            if _AC_AMPS_TO_CODE[amps_val] != code_val:
                ismart_payload.pop("currentLimitA", None)
                ismart_payload.pop("acCurrentCode", None)
                error_msg = "Çelişkili şarj akımı ve AC akım kodu."
                amps_val = None
                code_val = None
        if error_msg is None:
            if amps_val is not None and code_val is None:
                code_val = _AC_AMPS_TO_CODE[amps_val]
            if code_val is not None and amps_val is None:
                amps_val = _AC_CODE_TO_AMPS[code_val]
            if amps_val is not None:
                ws_params["currentLimitA"] = amps_val
                ismart_payload["currentLimitA"] = amps_val
            if code_val is not None:
                ws_params["acCurrentCode"] = code_val
                ismart_payload["acCurrentCode"] = code_val

    return ws_params, ismart_payload, error_msg


def _normalize_command_payload(command: str, raw_payload: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any]]:
    """Return (ws_params, ismart_payload) handling temperature/temperatureC, steeringHeat precedence, and AC codes."""
    ws_params, ismart_payload, _err = _validate_and_normalize_command_payload(command, raw_payload)
    return ws_params, ismart_payload


def _build_pong_payload(raw_ts: Any) -> dict[str, Any]:
    if raw_ts is None:
        return {"type": "pong", "ts": time.time() * 1000.0}
    if not isinstance(raw_ts, bool):
        f = _parse_finite_float(raw_ts)
        if f is not None:
            return {"type": "pong", "ts": int(raw_ts) if isinstance(raw_ts, int) else f}
    return {"type": "pong"}


def _build_viewer_status(db: Database, cfg: ServerConfig, live_hub: LiveHub, vin: str | None) -> dict[str, Any]:
    if not vin:
        return {
            "type": "status",
            "vin": None,
            "mg4controlConnected": False,
            "mg4controlLive": False,
            "lastSeenAt": None,
            "data": None,
        }
    vin_up = vin.strip().upper()
    connected = live_hub.is_vehicle_connected(vin_up)
    live_frame = live_hub.get_latest_frame(vin_up)
    base_sample = _resolve_locked_cached_doors(db.latest_sample(vin_up))
    merged = merge_vhal_over_sample(base_sample, live_frame, mg4_connected=connected)
    last_seen = live_hub.get_vehicle_last_seen(vin_up)
    db_1hz_ts = db.latest_1hz_ts(vin_up)
    if db_1hz_ts is not None and (last_seen is None or db_1hz_ts > last_seen):
        last_seen = db_1hz_ts
    if last_seen is None and isinstance(live_frame, dict) and live_frame.get("ts"):
        last_seen = float(live_frame["ts"])
    settings = _get_settings_dict(db, cfg)
    active_window_ms = settings["mg4controlActiveWindowMin"] * 60_000.0
    now_ms = time.time() * 1000.0
    mg4_live = bool(connected or (last_seen is not None and (now_ms - last_seen) <= active_window_ms))
    return {
        "type": "status",
        "vin": vin_up,
        "mg4controlConnected": connected,
        "mg4controlLive": mg4_live,
        "lastSeenAt": last_seen,
        "data": merged,
    }


async def _ws_receive_json_limited(ws: WebSocket, max_bytes: int) -> tuple[bool, dict[str, Any] | None]:
    """Receive one WS message with UTF-8 byte-size limit. Returns (too_big, parsed_dict_or_none)."""
    event = await ws.receive()
    if event.get("type") == "websocket.disconnect":
        raise WebSocketDisconnect(code=int(event.get("code") or 1000))
    if "text" in event and event["text"] is not None:
        raw = event["text"].encode("utf-8")
    elif "bytes" in event and event["bytes"] is not None:
        raw = event["bytes"]
    else:
        return False, None
    if len(raw) > max_bytes:
        return True, None
    try:
        parsed = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return False, None
    return False, parsed if isinstance(parsed, dict) else None


def _seconds_until_next_backup(tz_name: str, target_hour: int = 4) -> float:
    try:
        tz = ZoneInfo(tz_name)
    except Exception:
        tz = ZoneInfo("UTC")
    now = datetime.now(tz)
    nxt = now.replace(hour=target_hour, minute=0, second=0, microsecond=0)
    if nxt <= now:
        nxt += timedelta(days=1)
    return max(60.0, (nxt - now).total_seconds())


def create_app(config_overrides: dict[str, object] | None = None) -> FastAPI:
    cfg = load_config(config_overrides)

    @asynccontextmanager
    async def lifespan(app: FastAPI) -> AsyncIterator[None]:
        db = Database(cfg.db_path, cfg.backup_dir)
        try:
            rec = reconcile_fragmented_sessions(db, cfg)
            if any(rec.values()):
                logger.info("Reconciled fragmented sessions on startup: %s", rec)
        except Exception as exc:
            logger.exception("Session reconciliation failed on startup: %s", exc)
        try:
            san = sanitize_vhal_placeholder_tyres(db)
            if any(san.values()):
                logger.info("Sanitized placeholder tyre readings on startup: %s", san)
        except Exception as exc:
            logger.exception("Tyre placeholder sanitization failed on startup: %s", exc)
        try:
            bt_san = sanitize_mislabelled_batt_temp(db)
            if any(bt_san.values()):
                logger.info("Sanitized mislabelled batt_temp readings on startup: %s", bt_san)
        except Exception as exc:
            logger.exception("Mislabelled batt_temp sanitization failed on startup: %s", exc)
        box = SecretBox(load_or_create_secret_key(cfg.secret_key, cfg.secret_key_path))
        db.ensure_admin_user(cfg.admin_email, cfg.admin_password)
        live_hub = LiveHub()
        poller = AdaptivePoller(db, box, cfg, live_hub=live_hub)
        poller.last_status["paused"] = bool((db.get_json_kv("server.settings") or {}).get("dataPaused", False))

        app.state.cfg = cfg
        app.state.db = db
        app.state.box = box
        app.state.live_hub = live_hub
        app.state.poller = poller
        app.state.login_failures = defaultdict(deque)

        backup_task: asyncio.Task[None] | None = None

        async def _backup_loop() -> None:
            while True:
                wait_s = _seconds_until_next_backup(cfg.timezone, target_hour=4)
                await asyncio.sleep(wait_s)
                try:
                    path = await asyncio.to_thread(db.create_backup, cfg.backup_retain_count)
                    logger.info("Created daily backup: %s", path.name)
                except asyncio.CancelledError:
                    raise
                except Exception as exc:
                    logger.exception("Daily backup failed: %s", exc)

        if not cfg.disable_background:
            poller.start()
            backup_task = asyncio.create_task(_backup_loop(), name="mgt-daily-backup")

        try:
            yield
        finally:
            if backup_task:
                backup_task.cancel()
                try:
                    await backup_task
                except asyncio.CancelledError:
                    pass
            await live_hub.close_all()
            await poller.stop()
            db.close()

    app = FastAPI(title="MG Takip Self-Hosted", version="1.2.2", lifespan=lifespan)

    @app.middleware("http")
    async def security_headers(request: Request, call_next: Any) -> Response:
        response: Response = await call_next(request)
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["X-Frame-Options"] = "DENY"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers["Permissions-Policy"] = "geolocation=(), camera=(), microphone=()"
        return response

    def _get_db(request: Request) -> Database:
        return request.app.state.db

    def _get_cfg(request: Request) -> ServerConfig:
        return request.app.state.cfg

    def _get_box(request: Request) -> SecretBox:
        return request.app.state.box

    def _get_poller(request: Request) -> AdaptivePoller:
        return request.app.state.poller

    def _get_live_hub(request: Request) -> LiveHub:
        return request.app.state.live_hub

    def require_user(request: Request, authorization: str | None = Header(default=None)) -> dict[str, Any]:
        if not authorization or not authorization.lower().startswith("bearer "):
            raise HTTPException(status_code=401, detail="Authentication required")
        token = authorization[7:].strip()
        user = _get_db(request).get_session_user(token)
        if not user:
            raise HTTPException(status_code=401, detail="Invalid or expired session token")
        user["_token"] = token
        return user

    def require_device_key(
        request: Request,
        x_device_key: str | None = Header(default=None, alias="X-Device-Key"),
    ) -> dict[str, Any]:
        if not x_device_key:
            raise HTTPException(status_code=401, detail="X-Device-Key header required")
        dk = _get_db(request).verify_device_key(x_device_key.strip())
        if not dk:
            raise HTTPException(status_code=401, detail="Invalid or revoked device key")
        return dk

    # --- Health ---

    @app.get("/healthz")
    async def healthz() -> dict[str, Any]:
        return {"ok": True, "status": "healthy", "version": "1.2.2", "serverTime": time.time() * 1000.0}

    # --- Mobile / Web Auth ---

    @app.post("/api/mobile/login")
    async def mobile_login(body: LoginRequest, request: Request) -> JSONResponse:
        client_ip = (request.headers.get("x-forwarded-for") or "").split(",")[0].strip() or (
            request.client.host if request.client else "unknown"
        )
        now = time.monotonic()
        fails: deque[float] = request.app.state.login_failures[client_ip]
        while fails and (now - fails[0]) > LOGIN_WINDOW_SEC:
            fails.popleft()
        if len(fails) >= LOGIN_MAX_FAILS:
            return JSONResponse(
                status_code=429,
                content={"ok": False, "error": "too_many_attempts", "message": "Çok fazla deneme yapıldı."},
            )

        db = _get_db(request)
        user = db.authenticate_user(body.email, body.password)
        if not user:
            fails.append(now)
            return JSONResponse(
                status_code=401,
                content={"ok": False, "error": "invalid_credentials", "message": "E-posta veya şifre hatalı."},
            )

        fails.clear()
        token = db.create_session(user["id"], name=body.name or "MG Takip")
        return JSONResponse(
            content={
                "ok": True,
                "pending": False,
                "token": token,
                "email": user["email"],
                "userId": user["id"],
                "isAdmin": user["isAdmin"],
                "frozen": False,
            }
        )

    @app.post("/api/mobile/register")
    async def mobile_register() -> JSONResponse:
        return JSONResponse(
            status_code=403,
            content={"ok": False, "error": "registration_closed", "message": "Yeni kayıtlar kapalı."},
        )

    @app.post("/api/v1/logout")
    async def logout(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        token = user["_token"]
        _get_db(request).revoke_session(token)
        await _get_live_hub(request).disconnect_session(sha256_token(token))
        return {"ok": True}

    # --- Mobile Sync & Command Bridge (compatible with MgtServerClient.swift) ---

    @app.get("/api/mobile/sync")
    async def mobile_sync(
        request: Request,
        since: str | None = Query(default=None),
        order: str | None = Query(default=None),
        limit: int = Query(default=500, ge=1, le=2000),
        vin: str | None = Query(default=None),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        poller = _get_poller(request)
        live_hub = _get_live_hub(request)
        if order == "revision":
            try:
                raw_samples, cursor, has_more = db.sync_page(since, limit)
            except (ValueError, OverflowError) as exc:
                raise HTTPException(status_code=400, detail="Invalid sync cursor") from exc
        else:
            try:
                since_ms = float(since) if since else None
            except ValueError:
                since_ms = None
            raw_samples = db.list_samples_since(since_ms, limit=limit)
            max_ts = max((float(s.get("ts") or 0) for s in raw_samples), default=since_ms or 0.0)
            cursor = str(int(max_ts)) if max_ts > 0 else ""
            has_more = len(raw_samples) >= limit
        samples = [_resolve_locked_cached_doors(s) or s for s in raw_samples]
        vehicles = db.list_vehicles()
        active_vin = _resolve_vin(db, vin)
        latest_1hz_row = (
            db.query_one("SELECT * FROM telemetry_1hz WHERE vin = ? ORDER BY ts DESC LIMIT 1", (active_vin,))
            if active_vin
            else None
        )
        db_1hz = dict(latest_1hz_row) if latest_1hz_row else None
        mg4_connected = live_hub.is_vehicle_connected(active_vin) if active_vin else False
        live_frame = live_hub.get_latest_frame(active_vin) if active_vin else None
        if live_frame and (
            mg4_connected or float(live_frame.get("ts") or 0.0) >= float((db_1hz or {}).get("ts") or 0.0)
        ):
            latest_1hz = frame_to_latest1hz(live_frame, db_1hz)
        else:
            latest_1hz = db_1hz
        return {
            "ok": True,
            "cursor": cursor,
            "hasMore": has_more,
            "vehicles": vehicles,
            "samples": samples,
            "latest1hz": latest_1hz,
            "mg4controlConnected": mg4_connected,
            "settings": _get_settings_dict(db, cfg),
            "poller": poller.last_status,
            "serverTime": time.time() * 1000.0,
        }

    @app.post("/api/mobile/action")
    async def mobile_action(
        body: ActionRequest,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> JSONResponse:
        db = _get_db(request)
        cfg = _get_cfg(request)
        poller = _get_poller(request)
        live_hub = _get_live_hub(request)
        action = body.action.strip().lower()
        payload = dict(body.payload or {})

        if action in ("refresh", "poll"):
            vin = _resolve_vin(db, str(payload.get("vin") or ""))
            only = {vin} if vin else None
            res = await poller.poll_once(force=True, only_vins=only)
            if not res.get("ok"):
                return JSONResponse(
                    status_code=502,
                    content={"ok": False, "error": res.get("reason") or "poll_failed", "message": res.get("error") or "Durum yenilenemedi."},
                )
            sample = (
                merge_vhal_over_sample(
                    _resolve_locked_cached_doors(db.latest_sample(vin)),
                    live_hub.get_latest_frame(vin),
                    mg4_connected=live_hub.is_vehicle_connected(vin),
                )
                if vin
                else None
            )
            return JSONResponse(
                content={
                    "ok": True,
                    "message": "Araç durumu yenilendi.",
                    "sample": sample,
                    "poller": poller.last_status,
                    "result": res,
                }
            )

        if action != "command":
            return JSONResponse(
                status_code=400,
                content={"ok": False, "error": "unsupported_action", "message": f"Desteklenmeyen işlem: {action}"},
            )

        vin = _resolve_vin(db, str(payload.get("vin") or ""))
        command = str(payload.get("command") or "").strip()
        if not vin or not command:
            return JSONResponse(
                status_code=400,
                content={"ok": False, "error": "missing_params", "message": "VIN veya komut eksik."},
            )

        ws_params, ismart_payload, param_error = _validate_and_normalize_command_payload(command, payload)
        if param_error is not None:
            return JSONResponse(
                status_code=400,
                content={"ok": False, "error": "invalid_param", "message": param_error},
            )
        fallback_reason: str | None = None

        if command in MG4CONTROL_COMMANDS and live_hub.is_vehicle_connected(vin):
            cmd_timeout = (
                HEATED_SEATS_COMMAND_TIMEOUT_S
                if command == "heated_seats" and live_hub.cmd_timeout_s == DEFAULT_COMMAND_TIMEOUT_S
                else None
            )
            res = await live_hub.send_vehicle_command(vin, command, ws_params, timeout_s=cmd_timeout)
            status = str(res.get("status") or "error")
            req_id = res.get("requestId")
            if status == "ok":
                merged_live = merge_vhal_over_sample(
                    _resolve_locked_cached_doors(db.latest_sample(vin)),
                    live_hub.get_latest_frame(vin),
                    mg4_connected=live_hub.is_vehicle_connected(vin),
                )
                return JSONResponse(
                    content={
                        "ok": True,
                        "via": "mg4control",
                        "verified": bool(res.get("verified", True)),
                        "message": res.get("message") or "Komut MG4Control üzerinden uygulandı.",
                        "liveState": merged_live,
                        "requestId": req_id,
                    }
                )
            if status == "rejected":
                return JSONResponse(
                    status_code=409,
                    content={
                        "ok": False,
                        "error": "rejected_by_vehicle",
                        "rejected": True,
                        "via": "mg4control",
                        "reason": res.get("reason"),
                        "message": res.get("message") or "Komut araç tarafından reddedildi.",
                        "requestId": req_id,
                    },
                )
            fallback_reason = status
            logger.warning(
                "MG4Control WS command %s for %s failed (%s); falling back to SAIC iSmart.",
                command,
                vin,
                fallback_reason,
            )

        if command == "charge_current" and ismart_payload.get("targetSoc") is None:
            known_soc = live_hub.get_field(vin, "targetSoc")
            if known_soc is None:
                known_soc = db.latest_sample_field(vin, "targetSoc")
            if known_soc is not None:
                ismart_payload["targetSoc"] = known_soc
        elif command == "target_soc" and ismart_payload.get("currentLimitA") is None:
            known_amps = live_hub.get_field(vin, "chargeCurrentLimitA")
            if known_amps is None:
                live_code = live_hub.get_field(vin, "acCurrentCode")
                if live_code in _AC_CODE_TO_AMPS:
                    known_amps = _AC_CODE_TO_AMPS[int(live_code)]
            if known_amps is None:
                latest_s = db.latest_sample(vin)
                if (
                    isinstance(latest_s, dict)
                    and latest_s.get("acCurrentCode") == 4
                    and latest_s.get("chargeCurrentLimitA") is None
                ):
                    known_amps = 0
            if known_amps is None:
                known_amps = db.latest_sample_field(vin, "chargeCurrentLimitA")
            if known_amps is None:
                db_code = db.latest_sample_field(vin, "acCurrentCode")
                if isinstance(db_code, int) and not isinstance(db_code, bool) and db_code in _AC_CODE_TO_AMPS:
                    known_amps = _AC_CODE_TO_AMPS[db_code]
            if known_amps is not None:
                ismart_payload["currentLimitA"] = known_amps

        client = poller.build_client()
        if client is None:
            body_err: dict[str, Any] = {
                "ok": False,
                "error": "ismart_not_configured",
                "message": "Sunucuda SAIC iSmart hesabı bağlı değil.",
            }
            if fallback_reason is not None:
                body_err["fallbackReason"] = fallback_reason
            return JSONResponse(status_code=400, content=body_err)

        try:
            msg = await client.execute_command(vin, command, ismart_payload)
        except SaicError as err:
            err_body: dict[str, Any] = {"ok": False, "error": "saic_error", "message": str(err)}
            if fallback_reason is not None:
                err_body["fallbackReason"] = fallback_reason
            return JSONResponse(status_code=401 if err.auth_failed else 502, content=err_body)

        if not cfg.disable_background:
            poller.schedule_post_command_polls(vin)
        return JSONResponse(
            content={
                "ok": True,
                "via": "ismart",
                "fallbackReason": fallback_reason,
                "message": msg,
                "verifyDelaysSec": [6, 15, 26],
            }
        )

    # --- Write-Only MG4Control Ingest Endpoints (X-Device-Key ONLY) ---

    @app.get("/api/ingest/mg4control/ping")
    async def ingest_ping(dk: dict[str, Any] = Depends(require_device_key)) -> dict[str, Any]:
        return {
            "ok": True,
            "label": dk["label"],
            "vin": dk["vin"],
            "serverTime": time.time() * 1000.0,
        }

    @app.post("/api/ingest/mg4control/batch")
    async def ingest_mg4control_batch(
        request: Request,
        dk: dict[str, Any] = Depends(require_device_key),
    ) -> JSONResponse:
        payload = await _read_json_maybe_gzip(request)
        req_vin = str(payload.get("vin") or dk["vin"] or "").strip().upper()
        live_hub = getattr(request.app.state, "live_hub", None)
        veh_ver = live_hub.get_vehicle_version(req_vin) if live_hub is not None and req_vin else None
        try:
            result = ingest_batch(
                _get_db(request),
                _get_cfg(request),
                payload,
                bound_vin=dk["vin"],
                strip_batt_temp=_is_legacy_batt_temp_version(veh_ver),
            )
        except ValueError as exc:
            status = 403 if "different VIN" in str(exc) else 400
            return JSONResponse(status_code=status, content={"ok": False, "error": str(exc)})
        return JSONResponse(content=result)

    @app.post("/api/ingest/mg4control/history")
    async def ingest_mg4control_history(
        request: Request,
        dk: dict[str, Any] = Depends(require_device_key),
    ) -> JSONResponse:
        payload = await _read_json_maybe_gzip(request)
        try:
            result = ingest_batch(_get_db(request), _get_cfg(request), payload, bound_vin=dk["vin"])
        except ValueError as exc:
            status = 403 if "different VIN" in str(exc) else 400
            return JSONResponse(status_code=status, content={"ok": False, "error": str(exc)})
        return JSONResponse(content=result)

    @app.post("/api/ingest/mg4control/pricing-sync")
    async def ingest_mg4control_pricing_sync(
        request: Request,
        dk: dict[str, Any] = Depends(require_device_key),
    ) -> JSONResponse:
        payload = await _read_json_maybe_gzip(request)
        req_vin = str(payload.get("vin") or dk["vin"] or "").strip().upper() or None
        bound_vin = str(dk["vin"]).strip().upper() if dk.get("vin") else None
        if bound_vin and req_vin and req_vin != bound_vin:
            return JSONResponse(status_code=403, content={"ok": False, "error": "Device key bound to different VIN"})
        active_vin = req_vin or bound_vin
        changed, resp = sync_pricing_from_device(_get_db(request), _get_cfg(request), active_vin, payload)
        if changed:
            live_hub = _get_live_hub(request)
            await live_hub.broadcast_pricing_updated(
                {"vin": active_vin, "tariffs": resp["tariffs"]},
                vin=active_vin,
            )
        return JSONResponse(content=resp)

    # --- WebSocket Live 1 Hz & Command Endpoints ---

    @app.websocket("/api/ingest/mg4control/ws")
    async def ingest_mg4control_ws(ws: WebSocket) -> None:
        db: Database = ws.app.state.db
        live_hub: LiveHub = ws.app.state.live_hub
        raw_key = ws.headers.get("x-device-key")
        dk = db.verify_device_key(raw_key.strip()) if raw_key else None
        if not dk:
            await ws.accept()
            await ws.close(code=4401, reason="invalid_device_key")
            return

        req_vin = (ws.query_params.get("vin") or "").strip().upper() or None
        bound_vin = str(dk["vin"]).strip().upper() if dk.get("vin") else None
        if bound_vin and req_vin and req_vin != bound_vin:
            await ws.accept()
            await ws.close(code=4403, reason="vin_mismatch")
            return

        await ws.accept()
        active_vin = req_vin or bound_vin
        conn = None
        try:
            if active_vin:
                conn = await live_hub.register_vehicle(active_vin, ws, device_key_id=dk["id"])

            while True:
                too_big, msg = await _ws_receive_json_limited(ws, MAX_VEHICLE_FRAME_BYTES)
                if too_big:
                    await ws.close(code=1009, reason="message_too_big")
                    return
                if not isinstance(msg, dict):
                    continue
                msg_type = str(msg.get("type") or "").strip()

                if msg_type == "ping":
                    pong_payload = _build_pong_payload(msg.get("ts"))
                    if conn is not None:
                        await live_hub.touch_vehicle(conn)
                        await live_hub.send_vehicle_json(conn, pong_payload, allow_nan=False)
                    else:
                        await ws.send_text(
                            json.dumps(pong_payload, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
                        )
                elif msg_type == "hello":
                    hello_vin = str(msg.get("vin") or "").strip().upper() or active_vin
                    if bound_vin and hello_vin and hello_vin != bound_vin:
                        await ws.close(code=4403, reason="vin_mismatch")
                        return
                    if not hello_vin:
                        continue
                    version = str(msg.get("version") or "").strip() or None
                    allow_cmds = msg.get("allowRemoteCommands")
                    if conn is None or conn.vin != hello_vin:
                        if conn is not None:
                            await live_hub.unregister_vehicle(conn.vin, conn.conn_id)
                        active_vin = hello_vin
                        conn = await live_hub.register_vehicle(
                            active_vin,
                            ws,
                            device_key_id=dk["id"],
                            version=version,
                            allow_remote_commands=True if allow_cmds is None else bool(allow_cmds),
                        )
                    else:
                        await live_hub.update_vehicle_hello(
                            conn,
                            version=version,
                            allow_remote_commands=allow_cmds if isinstance(allow_cmds, bool) else None,
                        )
                    conn.accepts_destination = msg.get("acceptsDestination") is True
                    if conn.accepts_destination and conn.allow_remote_commands:
                        await _deliver_destination(db, live_hub, conn.vin)
                elif msg_type == "destination_ack" and conn and conn.accepts_destination:
                    db.execute("DELETE FROM pending_destinations WHERE vin=? AND request_id=?",
                               (conn.vin, str(msg.get("id") or "")))
                elif msg_type == "live_frame":
                    frame_vin = str(msg.get("vin") or "").strip().upper() or active_vin
                    if bound_vin and frame_vin and frame_vin != bound_vin:
                        await ws.close(code=4403, reason="vin_mismatch")
                        return
                    if conn is None and frame_vin:
                        active_vin = frame_vin
                        conn = await live_hub.register_vehicle(active_vin, ws, device_key_id=dk["id"])
                    if conn is not None and frame_vin == conn.vin:
                        data = msg.get("data")
                        if isinstance(data, dict):
                            if _is_legacy_batt_temp_version(conn.version) and any(
                                k in data for k in ("battTempC", "batt_temp_c", "batteryTempC")
                            ):
                                data = {
                                    k: v
                                    for k, v in data.items()
                                    if k not in ("battTempC", "batt_temp_c", "batteryTempC")
                                }
                            await live_hub.on_live_frame(
                                conn.vin,
                                data,
                                frame_ts=msg.get("ts"),
                                conn_id=conn.conn_id,
                            )
                elif msg_type == "command_result":
                    if conn is not None:
                        await live_hub.resolve_command_result(conn.vin, msg, conn_id=conn.conn_id)
        except WebSocketDisconnect:
            pass
        except Exception as exc:
            logger.debug("Vehicle WS closed with error: %s", exc)
        finally:
            if conn is not None:
                await live_hub.unregister_vehicle(conn.vin, conn.conn_id)

    @app.websocket("/api/v1/live/ws")
    async def v1_live_ws(ws: WebSocket) -> None:
        db: Database = ws.app.state.db
        cfg: ServerConfig = ws.app.state.cfg
        live_hub: LiveHub = ws.app.state.live_hub
        auth_header = ws.headers.get("authorization")
        req_vin = (ws.query_params.get("vin") or "").strip().upper() or None

        await ws.accept()
        viewer = None
        token_hash: str | None = None
        try:
            if auth_header:
                if not auth_header.lower().startswith("bearer "):
                    await ws.close(code=4401, reason="unauthorized")
                    return
                token = auth_header[7:].strip()
                user = db.get_session_user(token)
                if not user:
                    await ws.close(code=4401, reason="unauthorized")
                    return
                token_hash = sha256_token(token)
            else:
                try:
                    too_big, auth_msg = await asyncio.wait_for(
                        _ws_receive_json_limited(ws, MAX_VIEWER_FRAME_BYTES),
                        timeout=5.0,
                    )
                except asyncio.TimeoutError:
                    await ws.close(code=4401, reason="unauthorized")
                    return
                if too_big:
                    await ws.close(code=1009, reason="message_too_big")
                    return
                if not isinstance(auth_msg, dict) or auth_msg.get("type") != "auth":
                    await ws.close(code=4401, reason="unauthorized")
                    return
                raw_token = auth_msg.get("token")
                if not isinstance(raw_token, str) or not raw_token.strip():
                    await ws.close(code=4401, reason="unauthorized")
                    return
                token = raw_token.strip()
                user = db.get_session_user(token)
                if not user:
                    await ws.close(code=4401, reason="unauthorized")
                    return
                token_hash = sha256_token(token)
                if "vin" in auth_msg:
                    raw_vin = str(auth_msg.get("vin") or "").strip().upper()
                    req_vin = raw_vin or None

            viewer = await live_hub.add_viewer(ws, token_hash=token_hash, vin=req_vin)
            if viewer is None:
                await ws.close(code=1013, reason="too_many_viewers")
                return

            target_vin = viewer.vin or _resolve_vin(db, None)
            await live_hub.send_viewer_json(viewer.conn_id, _build_viewer_status(db, cfg, live_hub, target_vin))

            while True:
                too_big, msg = await _ws_receive_json_limited(ws, MAX_VIEWER_FRAME_BYTES)
                if too_big:
                    await ws.close(code=1009, reason="message_too_big")
                    return
                if not isinstance(msg, dict):
                    continue
                msg_type = str(msg.get("type") or "").strip()
                if msg_type == "ping":
                    await live_hub.send_viewer_json(
                        viewer.conn_id,
                        _build_pong_payload(msg.get("ts")),
                        allow_nan=False,
                    )
                elif msg_type == "subscribe":
                    sub_vin = str(msg.get("vin") or "").strip().upper() or None
                    await live_hub.update_viewer_vin(viewer.conn_id, sub_vin)
                    target_vin = sub_vin or _resolve_vin(db, None)
                    await live_hub.send_viewer_json(
                        viewer.conn_id,
                        _build_viewer_status(db, cfg, live_hub, target_vin),
                    )
        except WebSocketDisconnect:
            pass
        except Exception as exc:
            logger.debug("Viewer WS closed with error: %s", exc)
        finally:
            if viewer is not None:
                await live_hub.remove_viewer(viewer.conn_id)

    # --- Authenticated Web Dashboard API (/api/v1/*) ---

    @app.get("/api/v1/widget")
    async def v1_widget(
        request: Request,
        vin: str | None = Query(default=None),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        live_hub = _get_live_hub(request)
        vehicles = db.list_vehicles()
        active_vin = _resolve_vin(db, vin)
        now_ms = time.time() * 1000.0
        settings = _get_settings_dict(db, cfg)
        active_window_ms = settings["mg4controlActiveWindowMin"] * 60_000.0

        mg4_connected = live_hub.is_vehicle_connected(active_vin) if active_vin else False
        live_frame = live_hub.get_latest_frame(active_vin) if active_vin else None

        base_sample = _resolve_locked_cached_doors(db.latest_sample(active_vin)) if active_vin else None
        ismart_fallback: dict[str, Any] | None = None
        rem_source_ts: float | None = None
        if active_vin and base_sample and base_sample.get("source") == "mg4control":
            fb_row = db.query_one(
                "SELECT json FROM samples WHERE vin = ? AND source != 'mg4control' ORDER BY ts DESC LIMIT 1",
                (active_vin,),
            )
            if fb_row:
                try:
                    raw_fb = json.loads(str(fb_row["json"]))
                except Exception:
                    raw_fb = None
                if isinstance(raw_fb, dict):
                    ismart_fallback = _resolve_locked_cached_doors(raw_fb)
            merged_base = dict(base_sample)
            if merged_base.get("chargeRemainingMin") is not None and merged_base.get("ts"):
                rem_source_ts = float(merged_base["ts"])
            if ismart_fallback:
                for key in (
                    "targetSoc",
                    "locked",
                    "climateOn",
                    "gunConnected",
                    "chargeCode",
                    "chargeRemainingMin",
                    "chargingPowerKw",
                    "soc",
                    "rangeKm",
                ):
                    if merged_base.get(key) is None and ismart_fallback.get(key) is not None:
                        merged_base[key] = ismart_fallback[key]
                        if key == "chargeRemainingMin" and ismart_fallback.get("ts"):
                            rem_source_ts = float(ismart_fallback["ts"])
            base_sample = merged_base
        elif base_sample and base_sample.get("chargeRemainingMin") is not None and base_sample.get("ts"):
            rem_source_ts = float(base_sample["ts"])

        latest_sample = merge_vhal_over_sample(base_sample, live_frame, mg4_connected=mg4_connected)

        latest_1hz_row = (
            db.query_one("SELECT * FROM telemetry_1hz WHERE vin = ? ORDER BY ts DESC LIMIT 1", (active_vin,))
            if active_vin
            else None
        )
        db_1hz = dict(latest_1hz_row) if latest_1hz_row else None
        if live_frame and (
            mg4_connected or float(live_frame.get("ts") or 0.0) >= float((db_1hz or {}).get("ts") or 0.0)
        ):
            latest_1hz = frame_to_latest1hz(live_frame, db_1hz)
        else:
            latest_1hz = db_1hz

        candidates = [
            float(db_1hz["ts"]) if db_1hz and db_1hz.get("ts") else None,
            live_hub.get_vehicle_last_seen(active_vin) if active_vin else None,
            float(live_frame["ts"]) if live_frame and live_frame.get("ts") else None,
        ]
        valid_ts = [t for t in candidates if t is not None and t > 0]
        last_1hz_ts = max(valid_ts) if valid_ts else None
        mg4_live = bool(mg4_connected or (last_1hz_ts and (now_ms - last_1hz_ts) <= active_window_ms))

        matching_veh = next((v for v in vehicles if v.get("vin") == active_vin), vehicles[0] if vehicles else None)
        title = (matching_veh.get("name") or "").strip() if matching_veh else ""
        if not title and matching_veh:
            title = " ".join(p for p in (matching_veh.get("brand"), matching_veh.get("model")) if p).strip()

        s_ts = float(latest_sample.get("ts") or 0.0) if latest_sample else 0.0
        hz_ts = float(latest_1hz.get("ts") or 0.0) if latest_1hz else 0.0
        hz_newer = hz_ts > s_ts

        def _pick_newer(s_key: str, hz_key: str | None = None) -> Any:
            hkey = hz_key or s_key
            s_val = latest_sample.get(s_key) if latest_sample else None
            h_val = latest_1hz.get(hkey) if latest_1hz else None
            return (h_val if h_val is not None else s_val) if hz_newer else (s_val if s_val is not None else h_val)

        raw_chg = _pick_newer("charging", "charging")
        charging_flag = int(raw_chg) if raw_chg in (0, 1) else None
        raw_gun = latest_sample.get("gunConnected") if latest_sample else None
        gun_flag = int(raw_gun) if raw_gun in (0, 1) else None
        raw_is_dc = latest_1hz.get("is_dc") if (hz_newer and latest_1hz) else None
        charge_code = latest_sample.get("chargeCode") if latest_sample else None
        if raw_is_dc in (0, 1):
            is_dc_flag = int(raw_is_dc)
        elif charge_code is not None:
            is_dc_flag = 1 if int(charge_code) in (10, 11, 12) else 0
        elif latest_1hz and latest_1hz.get("is_dc") in (0, 1):
            is_dc_flag = int(latest_1hz["is_dc"])
        else:
            is_dc_flag = None

        if charging_flag == 0:
            power_kw = 0.0
            rem_min = None
            rem_ts = None
        else:
            hz_pow = latest_1hz.get("power_kw") if latest_1hz else None
            s_pow = latest_sample.get("chargingPowerKw") if latest_sample else None
            if hz_newer and hz_pow is not None:
                power_kw = abs(float(hz_pow))
            elif s_pow is not None:
                power_kw = abs(float(s_pow))
            elif hz_pow is not None:
                power_kw = abs(float(hz_pow))
            else:
                power_kw = None
            rem_min = latest_sample.get("chargeRemainingMin") if latest_sample else None
            if rem_min is not None:
                rem_ts = rem_source_ts if (rem_source_ts is not None and rem_source_ts > 0) else (s_ts if s_ts > 0 else None)
            else:
                rem_ts = None

        updated_at = max(s_ts, hz_ts) if max(s_ts, hz_ts) > 0 else None
        raw_locked = latest_sample.get("locked") if latest_sample else None
        raw_climate = latest_sample.get("climateOn") if latest_sample else None
        raw_speed = _pick_newer("speedKmh", "speed_kmh")

        return {
            "ok": True,
            "activeVin": active_vin,
            "vehicleTitle": title or None,
            "soc": _pick_newer("soc", "soc"),
            "rangeKm": _pick_newer("rangeKm", "range_km"),
            "targetSoc": latest_sample.get("targetSoc") if latest_sample else None,
            "locked": int(raw_locked) if raw_locked in (0, 1) else None,
            "climateOn": int(raw_climate) if raw_climate in (0, 1) else None,
            "charging": charging_flag,
            "gunConnected": gun_flag,
            "isDc": is_dc_flag,
            "chargingPowerKw": round(power_kw, 2) if power_kw is not None else None,
            "chargeRemainingMin": rem_min,
            "chargeRemainingTs": rem_ts,
            "speedKmh": raw_speed,
            "updatedAt": updated_at,
            "mg4controlLive": mg4_live,
            "mg4controlConnected": mg4_connected,
            "serverTime": now_ms,
        }

    @app.get("/api/v1/overview")
    async def v1_overview(
        request: Request,
        vin: str | None = Query(default=None),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        poller = _get_poller(request)
        live_hub = _get_live_hub(request)
        vehicles = db.list_vehicles()
        active_vin = _resolve_vin(db, vin)
        now_ms = time.time() * 1000.0
        settings = _get_settings_dict(db, cfg)
        active_window_ms = settings["mg4controlActiveWindowMin"] * 60_000.0

        mg4_connected = live_hub.is_vehicle_connected(active_vin) if active_vin else False
        live_frame = live_hub.get_latest_frame(active_vin) if active_vin else None
        live_viewers = live_hub.viewer_count(active_vin)

        base_sample = _resolve_locked_cached_doors(db.latest_sample(active_vin)) if active_vin else None
        latest_sample = merge_vhal_over_sample(base_sample, live_frame, mg4_connected=mg4_connected)

        latest_1hz_row = (
            db.query_one("SELECT * FROM telemetry_1hz WHERE vin = ? ORDER BY ts DESC LIMIT 1", (active_vin,))
            if active_vin
            else None
        )
        db_1hz = dict(latest_1hz_row) if latest_1hz_row else None
        if live_frame and (
            mg4_connected or float(live_frame.get("ts") or 0.0) >= float((db_1hz or {}).get("ts") or 0.0)
        ):
            latest_1hz = frame_to_latest1hz(live_frame, db_1hz)
        else:
            latest_1hz = db_1hz

        candidates = [
            float(db_1hz["ts"]) if db_1hz and db_1hz.get("ts") else None,
            live_hub.get_vehicle_last_seen(active_vin) if active_vin else None,
            float(live_frame["ts"]) if live_frame and live_frame.get("ts") else None,
        ]
        valid_ts = [t for t in candidates if t is not None and t > 0]
        last_1hz_ts = max(valid_ts) if valid_ts else None
        mg4_live = bool(mg4_connected or (last_1hz_ts and (now_ms - last_1hz_ts) <= active_window_ms))

        min_trip_km = _resolve_min_trip_km(db, cfg)
        trip_stats = (
            db.query_one(
                """
                SELECT COUNT(*) AS cnt,
                       COALESCE(SUM(distance_km), 0) AS km,
                       COALESCE(SUM(net_kwh), 0) AS net_kwh,
                       COALESCE(SUM(regen_kwh), 0) AS regen_kwh,
                       COALESCE(SUM(cost_try), 0) AS cost_try
                FROM trips
                WHERE vin = ? AND (? <= 0 OR COALESCE(distance_km, 0) >= ?)
                """,
                (active_vin, min_trip_km, min_trip_km),
            )
            if active_vin
            else None
        )
        charge_stats = (
            db.query_one(
                """
                SELECT COUNT(*) AS cnt,
                       COALESCE(SUM(energy_kwh), 0) AS kwh,
                       COALESCE(SUM(cost_try), 0) AS cost_try
                FROM charges WHERE vin = ?
                """,
                (active_vin,),
            )
            if active_vin
            else None
        )
        point_count_row = (
            db.query_one("SELECT COUNT(*) AS cnt FROM telemetry_1hz WHERE vin = ?", (active_vin,))
            if active_vin
            else None
        )
        weighted_price = compute_weighted_energy_price(db, cfg, active_vin) if active_vin else settings["acPriceTry"]

        acct = db.get_json_kv("ismart.account")
        ismart_summary = {
            "linked": bool(acct and acct.get("username")),
            "region": acct.get("region") if acct else None,
            "username": acct.get("username") if acct else None,
            "status": acct.get("status") if acct else "unconfigured",
            "lastError": acct.get("lastError") if acct else None,
            "tokenExpiresAt": acct.get("tokenExpiresAt") if acct else None,
        }

        db_size = cfg.db_path.stat().st_size if cfg.db_path.exists() else 0
        backups = db.list_backups()

        return {
            "ok": True,
            "user": {"email": user["email"], "isAdmin": user["isAdmin"]},
            "vehicles": vehicles,
            "activeVin": active_vin,
            "latestSample": latest_sample,
            "latest1hz": latest_1hz,
            "mg4controlLastSeenAt": last_1hz_ts,
            "mg4controlLive": mg4_live,
            "mg4controlConnected": mg4_connected,
            "liveViewers": live_viewers,
            "poller": poller.last_status,
            "ismart": ismart_summary,
            "totals": {
                "tripCount": int(trip_stats["cnt"]) if trip_stats else 0,
                "distanceKm": round(float(trip_stats["km"]), 1) if trip_stats else 0.0,
                "netKwh": round(float(trip_stats["net_kwh"]), 2) if trip_stats else 0.0,
                "regenKwh": round(float(trip_stats["regen_kwh"]), 2) if trip_stats else 0.0,
                "tripCostTry": round(float(trip_stats["cost_try"]), 2) if trip_stats else 0.0,
                "chargeCount": int(charge_stats["cnt"]) if charge_stats else 0,
                "chargedKwh": round(float(charge_stats["kwh"]), 2) if charge_stats else 0.0,
                "chargeCostTry": round(float(charge_stats["cost_try"]), 2) if charge_stats else 0.0,
                "raw1hzPoints": int(point_count_row["cnt"]) if point_count_row else 0,
                "weightedEnergyPriceTry": weighted_price,
            },
            "storage": {
                "dbSizeBytes": db_size,
                "backupCount": len(backups),
                "latestBackupAt": backups[0]["createdAt"] if backups else None,
            },
            "serverTime": now_ms,
        }

    def history_cursor(cursor: str | None) -> tuple[float, str]:
        if cursor is None:
            return float("inf"), ""
        try:
            ts, key = cursor.split(":", 1)
            return float(ts), key
        except ValueError as exc:
            raise HTTPException(status_code=400, detail="Invalid history cursor") from exc

    @app.get("/api/v1/charges")
    async def v1_charges(
        request: Request,
        vin: str | None = Query(default=None),
        cursor: str | None = Query(default=None, max_length=200),
        limit: int = Query(default=100, ge=1, le=500),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        active_vin = _resolve_vin(db, vin)
        if not active_vin:
            return {"ok": True, "charges": []}
        ts, key = history_cursor(cursor)
        rows = db.query_all(
            "SELECT * FROM charges WHERE vin = ? AND (start_ts, id) < (?, ?) ORDER BY start_ts DESC, id DESC LIMIT ?",
            (active_vin, ts, key, limit + 1),
        )
        next_cursor = f"{rows[limit - 1]['start_ts']}:{rows[limit - 1]['id']}" if len(rows) > limit else None
        return {"ok": True, "nextCursor": next_cursor, "charges": [_charge_dict(r) for r in rows[:limit]]}

    @app.get("/api/v1/charges/compare")
    async def v1_charges_compare(
        request: Request,
        a: str = Query(min_length=1),
        b: str = Query(min_length=1),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        comp = build_charge_comparison(_get_db(request), a, b)
        if not comp["a"] or not comp["b"]:
            raise HTTPException(status_code=404, detail="One or both charge sessions not found")
        return {"ok": True, **comp}

    @app.get("/api/v1/charges/{charge_id}")
    async def v1_charge_detail(
        charge_id: str,
        request: Request,
        maxPoints: int = Query(default=360, ge=20, le=2000),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        detail = get_charge_detail(_get_db(request), charge_id, max_points=maxPoints)
        if not detail:
            raise HTTPException(status_code=404, detail="Charge session not found")
        return {"ok": True, **detail}

    @app.patch("/api/v1/charges/{charge_id}/cost")
    async def v1_charge_cost_patch(
        charge_id: str,
        body: ChargeCostPatch,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        updated = apply_charge_cost(
            _get_db(request),
            _get_cfg(request),
            charge_id,
            cost_try=body.costTry,
            unit_price_try=body.unitPriceTry,
            currency=body.currency,
        )
        if not updated:
            raise HTTPException(status_code=404, detail="Charge session not found")
        live_hub = _get_live_hub(request)
        ov = charge_override_dict(updated)
        meta = get_tariffs_meta(_get_db(request), _get_cfg(request))
        vin_str = str(updated["vin"])
        await live_hub.push_pricing_sync({"tariffs": meta, "chargeOverrides": [ov]}, vin=vin_str)
        await live_hub.broadcast_pricing_updated({"vin": vin_str, "chargeId": charge_id}, vin=vin_str)
        return {"ok": True, "charge": _charge_dict(updated)}

    @app.get("/api/v1/charges/{charge_id}/export")
    async def v1_charge_export(
        charge_id: str,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> Response:
        csv_text = export_charge_csv(_get_db(request), charge_id)
        if csv_text is None:
            raise HTTPException(status_code=404, detail="Charge session not found")
        fname = f"charge_{_safe_filename_part(charge_id)}.csv"
        return PlainTextResponse(
            content=csv_text,
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="{fname}"'},
        )

    @app.get("/api/v1/trips")
    async def v1_trips(
        request: Request,
        vin: str | None = Query(default=None),
        cursor: str | None = Query(default=None, max_length=200),
        limit: int = Query(default=100, ge=1, le=500),
        minDistanceKm: float | None = Query(default=None, ge=0.0, le=50.0),
        includeShort: bool = Query(default=False),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        active_vin = _resolve_vin(db, vin)
        if not active_vin:
            return {"ok": True, "trips": []}
        min_km = _resolve_min_trip_km(db, cfg, override=minDistanceKm, include_short=includeShort)
        ts, key = history_cursor(cursor)
        rows = db.query_all(
            """
            SELECT * FROM trips
            WHERE vin = ? AND (? <= 0 OR COALESCE(distance_km, 0) >= ?)
            AND (start_ts, id) < (?, ?) ORDER BY start_ts DESC, id DESC LIMIT ?
            """,
            (active_vin, min_km, min_km, ts, key, limit + 1),
        )
        next_cursor = f"{rows[limit - 1]['start_ts']}:{rows[limit - 1]['id']}" if len(rows) > limit else None
        return {"ok": True, "nextCursor": next_cursor, "trips": [_trip_dict(r) for r in rows[:limit]]}

    @app.get("/api/v1/trips/{trip_id}")
    async def v1_trip_detail(
        trip_id: str,
        request: Request,
        maxPoints: int = Query(default=360, ge=20, le=2000),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        detail = get_trip_detail(_get_db(request), trip_id, max_points=maxPoints)
        if not detail:
            raise HTTPException(status_code=404, detail="Trip not found")
        return {"ok": True, **detail}

    @app.get("/api/v1/trips/{trip_id}/export")
    async def v1_trip_export(
        trip_id: str,
        request: Request,
        fmt: str = Query(default="csv", alias="format"),
        user: dict[str, Any] = Depends(require_user),
    ) -> Response:
        db = _get_db(request)
        safe_id = _safe_filename_part(trip_id)
        if fmt.lower() == "gpx":
            gpx_text = export_trip_gpx(db, trip_id)
            if gpx_text is None:
                raise HTTPException(status_code=404, detail="Trip not found")
            return PlainTextResponse(
                content=gpx_text,
                media_type="application/gpx+xml; charset=utf-8",
                headers={"Content-Disposition": f'attachment; filename="trip_{safe_id}.gpx"'},
            )
        csv_text = export_trip_csv(db, trip_id)
        if csv_text is None:
            raise HTTPException(status_code=404, detail="Trip not found")
        return PlainTextResponse(
            content=csv_text,
            media_type="text/csv; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="trip_{safe_id}.csv"'},
        )

    @app.get("/api/v1/health")
    async def v1_health(
        request: Request,
        vin: str | None = Query(default=None),
        months: int = Query(default=12, ge=1, le=60),
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        active_vin = _resolve_vin(db, vin)
        if not active_vin:
            return {
                "ok": True,
                "vin": None,
                "latestSohPct": None,
                "sohTrend": [],
                "tyres": None,
                "batteryTemp": None,
                "weightedEnergyPriceTry": get_tariffs(db, cfg)["acPriceTry"],
                "monthly": [],
            }
        min_trip_km = _resolve_min_trip_km(db, cfg)
        return {
            "ok": True,
            **build_health_report(db, cfg, active_vin, months=months, min_trip_distance_km=min_trip_km),
        }

    @app.get("/api/v1/settings")
    async def v1_settings_get(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        vin = _resolve_vin(db, None)
        weighted = compute_weighted_energy_price(db, cfg, vin) if vin else get_tariffs(db, cfg)["acPriceTry"]
        return {"ok": True, "settings": _get_settings_dict(db, cfg), "weightedEnergyPriceTry": weighted}

    @app.post("/api/v1/vehicles/{vin}/destination")
    async def send_destination(
        vin: str, body: Destination, request: Request, user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, bool]:
        db = _get_db(request)
        vin = vin.strip().upper()
        if not _map_link(body.url):
            raise HTTPException(status_code=422, detail="Unsupported map URL")
        if not db.query_one("SELECT 1 FROM vehicles WHERE vin = ?", (vin,)):
            raise HTTPException(status_code=404, detail="Vehicle not found")
        db.execute("INSERT OR REPLACE INTO pending_destinations(vin,request_id,url,expires_at) VALUES (?,?,?,?)",
                   (vin, uuid4().hex, body.url, int(time.time()) + 86400))
        await _deliver_destination(db, request.app.state.live_hub, vin)
        return {"ok": True}

    @app.patch("/api/v1/vehicles/{vin}")
    async def v1_vehicle_patch(
        vin: str,
        body: VehiclePatch,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        updated = _get_db(request).update_vehicle_name(vin, body.name)
        if not updated:
            raise HTTPException(status_code=404, detail="Vehicle not found")
        return {"ok": True, "vehicle": updated}

    @app.put("/api/v1/settings")
    @app.patch("/api/v1/settings")
    async def v1_settings_put(
        body: SettingsPatch,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        poller = _get_poller(request)
        live_hub = _get_live_hub(request)
        current = db.get_json_kv("server.settings") or {}
        tariff_changed = False
        pause_changed = False
        for field_name in (
            "acPriceTry",
            "dcPriceTry",
            "pollIdleMin",
            "pollNightMin",
            "pollChargingMin",
            "mg4controlActiveWindowMin",
            "minTripDistanceKm",
        ):
            val = getattr(body, field_name)
            if val is not None:
                if field_name in ("acPriceTry", "dcPriceTry") and current.get(field_name) != val:
                    tariff_changed = True
                current[field_name] = val
        if tariff_changed:
            current["tariffsUpdatedAt"] = time.time() * 1000.0
        if body.dataPaused is not None:
            pause_changed = bool(current.get("dataPaused", False)) != bool(body.dataPaused)
            current["dataPaused"] = bool(body.dataPaused)
        if body.savedPlaces is not None:
            current["savedPlaces"] = _sanitize_saved_places(body.savedPlaces)
        db.set_json_kv("server.settings", current)
        if pause_changed:
            paused = bool(current.get("dataPaused", False))
            poller.last_status["paused"] = paused
            if paused:
                poller.last_status["nextPollAt"] = None
            else:
                interval_sec = poller._current_interval_sec()
                poller.last_status["nextPollAt"] = time.time() * 1000.0 + interval_sec * 1000.0
                poller.trigger_poll_now()
        if tariff_changed:
            for v in db.list_vehicles():
                recalculate_weighted_trips(db, cfg, v["vin"])
            meta = get_tariffs_meta(db, cfg)
            await live_hub.push_pricing_sync({"tariffs": meta, "chargeOverrides": []})
            await live_hub.broadcast_pricing_updated({"tariffs": meta})
        vin = _resolve_vin(db, None)
        weighted = compute_weighted_energy_price(db, cfg, vin) if vin else get_tariffs(db, cfg)["acPriceTry"]
        return {"ok": True, "settings": _get_settings_dict(db, cfg), "weightedEnergyPriceTry": weighted}

    # --- SAIC iSmart Account ---

    @app.get("/api/v1/ismart")
    async def v1_ismart_get(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        acct = _get_db(request).get_json_kv("ismart.account") or {}
        return {
            "ok": True,
            "linked": bool(acct.get("username")),
            "region": acct.get("region") or "TR",
            "username": acct.get("username") or "",
            "usernameIsEmail": bool(acct.get("usernameIsEmail", True)),
            "phoneCountryCode": acct.get("phoneCountryCode") or "+90",
            "status": acct.get("status") or "unconfigured",
            "lastError": acct.get("lastError"),
            "tokenExpiresAt": acct.get("tokenExpiresAt"),
            "regions": [{"key": k, "label": spec.label} for k, spec in REGIONS.items()],
        }

    @app.post("/api/v1/ismart")
    async def v1_ismart_set(
        body: IsmartConfigRequest,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> JSONResponse:
        db = _get_db(request)
        box = _get_box(request)
        poller = _get_poller(request)
        region_key = body.region.strip().upper()
        if region_key not in REGIONS:
            return JSONResponse(status_code=400, content={"ok": False, "error": "invalid_region"})

        client = SaicClient(
            region=region_key,
            username=body.username.strip(),
            password=body.password,
            username_is_email=body.usernameIsEmail,
            phone_country_code=body.phoneCountryCode,
        )
        try:
            access_token, expires_at_ms = await client.login()
            vehicles = await client.list_vehicles()
        except SaicError as err:
            return JSONResponse(
                status_code=401 if err.auth_failed else 502,
                content={"ok": False, "error": "saic_login_failed", "message": str(err)},
            )

        db.set_kv("ismart.password.enc", box.encrypt(body.password))
        db.set_kv("ismart.token.enc", box.encrypt(access_token))
        db.set_json_kv(
            "ismart.account",
            {
                "region": region_key,
                "username": body.username.strip(),
                "usernameIsEmail": body.usernameIsEmail,
                "phoneCountryCode": body.phoneCountryCode,
                "tokenExpiresAt": expires_at_ms,
                "status": "ok",
                "lastError": None,
            },
        )
        for v in vehicles:
            db.upsert_vehicle(v)
        poller.trigger_poll_now()
        return JSONResponse(content={"ok": True, "vehicles": vehicles})

    @app.delete("/api/v1/ismart")
    async def v1_ismart_delete(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        db = _get_db(request)
        db.delete_kv("ismart.account")
        db.delete_kv("ismart.password.enc")
        db.delete_kv("ismart.token.enc")
        return {"ok": True}

    # --- MG4Control Write-Only Device Keys ---

    @app.get("/api/v1/device-keys")
    async def v1_device_keys_list(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        return {"ok": True, "keys": _get_db(request).list_device_keys()}

    @app.post("/api/v1/device-keys")
    async def v1_device_keys_create(
        body: DeviceKeyCreateRequest,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        created = _get_db(request).create_device_key(body.label, body.vin)
        return {"ok": True, "key": created}

    @app.delete("/api/v1/device-keys/{key_id}")
    async def v1_device_keys_delete(
        key_id: str,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> dict[str, Any]:
        revoked = _get_db(request).revoke_device_key(key_id)
        if not revoked:
            raise HTTPException(status_code=404, detail="Device key not found")
        await _get_live_hub(request).disconnect_device_key(key_id)
        return {"ok": True}

    # --- Hot SQLite Backups ---

    @app.get("/api/v1/backups")
    async def v1_backups_list(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        return {"ok": True, "backups": _get_db(request).list_backups()}

    @app.post("/api/v1/backups")
    @app.post("/api/v1/backups/run")
    async def v1_backups_run(request: Request, user: dict[str, Any] = Depends(require_user)) -> dict[str, Any]:
        db = _get_db(request)
        cfg = _get_cfg(request)
        path = await asyncio.to_thread(db.create_backup, cfg.backup_retain_count)
        return {
            "ok": True,
            "created": {
                "filename": path.name,
                "size": path.stat().st_size,
                "createdAt": path.stat().st_mtime * 1000.0,
            },
            "backups": db.list_backups(),
        }

    @app.get("/api/v1/backups/{filename}")
    async def v1_backups_download(
        filename: str,
        request: Request,
        user: dict[str, Any] = Depends(require_user),
    ) -> FileResponse:
        if not BACKUP_FILENAME_RE.match(filename):
            raise HTTPException(status_code=400, detail="Invalid backup filename")
        cfg = _get_cfg(request)
        backup_dir = cfg.backup_dir.resolve()
        candidate = (backup_dir / filename).resolve()
        if candidate.parent != backup_dir or not candidate.is_file():
            raise HTTPException(status_code=404, detail="Backup file not found")
        return FileResponse(
            path=candidate,
            media_type="application/gzip",
            filename=filename,
        )

    # --- Web Dashboard Static Mount ---
    if WEB_DIR.is_dir():
        app.mount("/", StaticFiles(directory=str(WEB_DIR), html=True), name="web")

    return app


app = create_app()
