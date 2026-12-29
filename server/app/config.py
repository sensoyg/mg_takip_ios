from __future__ import annotations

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

    @property
    def db_path(self) -> Path:
        return self.data_dir / "mgtakip-server.sqlite"

    @property
    def backup_dir(self) -> Path:
        return self.data_dir / "backups"

    @property
    def secret_key_path(self) -> Path:
        return self.data_dir / ".secret_key"


def load_config(overrides: dict[str, object] | None = None) -> ServerConfig:
    env = os.environ
    data_dir_raw = str((overrides or {}).get("data_dir") or env.get("MGT_DATA_DIR") or "./data")
    cfg = ServerConfig(
        data_dir=Path(data_dir_raw).expanduser().resolve(),
        admin_email=str((overrides or {}).get("admin_email") or env.get("MGT_ADMIN_EMAIL") or "admin@mgtakip.local").strip().lower(),
        admin_password=str((overrides or {}).get("admin_password") or env.get("MGT_ADMIN_PASSWORD") or ""),
        secret_key=str((overrides or {}).get("secret_key") or env.get("MGT_SECRET_KEY") or "").strip(),
        timezone=str((overrides or {}).get("timezone") or env.get("MGT_TZ") or "Europe/Istanbul").strip(),
        ac_price_try=float((overrides or {}).get("ac_price_try") or env.get("MGT_AC_PRICE_TRY") or 2.60),
        dc_price_try=float((overrides or {}).get("dc_price_try") or env.get("MGT_DC_PRICE_TRY") or 10.50),
        poll_idle_min=max(5, int((overrides or {}).get("poll_idle_min") or env.get("MGT_POLL_IDLE_MIN") or 20)),
        poll_night_min=max(15, int((overrides or {}).get("poll_night_min") or env.get("MGT_POLL_NIGHT_MIN") or 60)),
        mg4control_active_window_min=max(
            1, int((overrides or {}).get("mg4control_active_window_min") or env.get("MGT_MG4CONTROL_ACTIVE_WINDOW_MIN") or 5)
        ),
        backup_retain_count=max(1, int((overrides or {}).get("backup_retain_count") or env.get("MGT_BACKUP_RETAIN") or 7)),
        disable_background=bool(
            (overrides or {}).get("disable_background")
            if overrides and "disable_background" in overrides
            else env.get("MGT_DISABLE_BACKGROUND", "0") in ("1", "true", "TRUE", "yes")
        ),
        domain=str((overrides or {}).get("domain") or env.get("MGT_DOMAIN") or "localhost").strip(),
    )
    return cfg
