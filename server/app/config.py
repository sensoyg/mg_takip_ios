from __future__ import annotations

import math
import os
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class ServerConfig:
    data_dir: Path
    admin_email: str
    admin_password: str
    secret_key: str
    timezone: str
    ac_price_try: float
    dc_price_try: float
    poll_idle_min: int
    poll_night_min: int
    mg4control_active_window_min: int
    backup_retain_count: int
    disable_background: bool
    domain: str
    min_trip_distance_km: float = 0.3
    poll_charging_min: int = 5

    @property
    def db_path(self) -> Path:
        return self.data_dir / "mgtakip-server.sqlite"

    @property
    def backup_dir(self) -> Path:
        return self.data_dir / "backups"

    @property
    def secret_key_path(self) -> Path:
        return self.data_dir / ".secret_key"


def _pick_raw(overrides: dict[str, object] | None, override_key: str, env_key: str, default: object) -> object:
    if overrides and override_key in overrides and overrides[override_key] is not None:
        return overrides[override_key]
    env_val = os.environ.get(env_key)
    if env_val is not None and env_val.strip() != "":
        return env_val
    return default


def _clamp_min_trip_km(val: object, default: float = 0.3) -> float:
    f = float(val)  # type: ignore[arg-type]
    if not math.isfinite(f):
        return default
    return max(0.0, min(50.0, f))


def load_config(overrides: dict[str, object] | None = None) -> ServerConfig:
    env = os.environ
    data_dir_raw = str(_pick_raw(overrides, "data_dir", "MGT_DATA_DIR", "./data")).strip() or "./data"
    admin_email_raw = str(_pick_raw(overrides, "admin_email", "MGT_ADMIN_EMAIL", "admin@mgtakip.local")).strip().lower()
    timezone_raw = str(_pick_raw(overrides, "timezone", "MGT_TZ", "Europe/Istanbul")).strip() or "Europe/Istanbul"
    domain_raw = str(_pick_raw(overrides, "domain", "MGT_DOMAIN", "localhost")).strip() or "localhost"
    cfg = ServerConfig(
        data_dir=Path(data_dir_raw).expanduser().resolve(),
        admin_email=admin_email_raw or "admin@mgtakip.local",
        admin_password=str(_pick_raw(overrides, "admin_password", "MGT_ADMIN_PASSWORD", "")),
        secret_key=str(_pick_raw(overrides, "secret_key", "MGT_SECRET_KEY", "")).strip(),
        timezone=timezone_raw,
        ac_price_try=max(0.0, float(_pick_raw(overrides, "ac_price_try", "MGT_AC_PRICE_TRY", 2.60))),  # type: ignore[arg-type]
        dc_price_try=max(0.0, float(_pick_raw(overrides, "dc_price_try", "MGT_DC_PRICE_TRY", 10.50))),  # type: ignore[arg-type]
        poll_idle_min=max(5, int(_pick_raw(overrides, "poll_idle_min", "MGT_POLL_IDLE_MIN", 20))),  # type: ignore[arg-type]
        poll_night_min=max(15, int(_pick_raw(overrides, "poll_night_min", "MGT_POLL_NIGHT_MIN", 60))),  # type: ignore[arg-type]
        mg4control_active_window_min=max(
            1, int(_pick_raw(overrides, "mg4control_active_window_min", "MGT_MG4CONTROL_ACTIVE_WINDOW_MIN", 5))  # type: ignore[arg-type]
        ),
        backup_retain_count=max(1, int(_pick_raw(overrides, "backup_retain_count", "MGT_BACKUP_RETAIN", 7))),  # type: ignore[arg-type]
        disable_background=bool(
            overrides["disable_background"]
            if overrides and "disable_background" in overrides and overrides["disable_background"] is not None
            else env.get("MGT_DISABLE_BACKGROUND", "0") in ("1", "true", "TRUE", "yes")
        ),
        domain=domain_raw,
        min_trip_distance_km=_clamp_min_trip_km(
            _pick_raw(overrides, "min_trip_distance_km", "MGT_MIN_TRIP_DISTANCE_KM", 0.3)
        ),
        poll_charging_min=max(
            2, min(60, int(_pick_raw(overrides, "poll_charging_min", "MGT_POLL_CHARGING_MIN", 5)))  # type: ignore[arg-type]
        ),
    )
    return cfg
