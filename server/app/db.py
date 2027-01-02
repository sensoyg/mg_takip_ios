from __future__ import annotations

import gzip
import math
import json
import shutil
import sqlite3
import threading
import time
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterator

from .security import generate_device_key, generate_session_token, hash_password, sha256_token, verify_password

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS users (
  id TEXT PRIMARY KEY,
  email TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  is_admin INTEGER NOT NULL DEFAULT 0,
  created_at REAL NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  name TEXT,
  created_at REAL NOT NULL,
  last_used_at REAL NOT NULL,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS device_keys (
  id TEXT PRIMARY KEY,
  label TEXT NOT NULL,
  key_prefix TEXT NOT NULL,
  key_hash TEXT NOT NULL UNIQUE,
  vin TEXT,
  created_at REAL NOT NULL,
  last_used_at REAL,
  revoked INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS kv (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS pending_destinations (
  vin TEXT PRIMARY KEY,
  request_id TEXT NOT NULL,
  url TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS vehicles (
  vin TEXT PRIMARY KEY,
  name TEXT,
  brand TEXT,
  model TEXT,
  model_year TEXT,
  colour TEXT,
  series TEXT,
  battery_capacity_kwh REAL,
  capabilities_json TEXT,
  active INTEGER NOT NULL DEFAULT 1
);

CREATE TABLE IF NOT EXISTS session_rollups (
    id TEXT PRIMARY KEY,
    state TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS samples (
  vin TEXT NOT NULL,
  ts REAL NOT NULL,
  source TEXT NOT NULL,
  json TEXT NOT NULL,
  PRIMARY KEY (vin, ts)
);
CREATE INDEX IF NOT EXISTS idx_samples_ts ON samples (ts);

CREATE TABLE IF NOT EXISTS trips (
  id TEXT PRIMARY KEY,
  vin TEXT NOT NULL,
  source TEXT NOT NULL,
  start_ts REAL NOT NULL,
  end_ts REAL,
  distance_km REAL,
  duration_s REAL,
  start_soc REAL,
  end_soc REAL,
  consumed_kwh REAL,
  regen_kwh REAL,
  net_kwh REAL,
  avg_kwh_per_100km REAL,
  max_speed_kmh REAL,
  avg_speed_kmh REAL,
  ascent_m REAL,
  descent_m REAL,
  start_lat REAL,
  start_lon REAL,
  end_lat REAL,
  end_lon REAL,
  cost_try REAL,
  unit_price_try REAL,
  cost_source TEXT,
  outside_temp_avg_c REAL,
  batt_temp_avg_c REAL,
  soh_pct REAL,
  profile_name TEXT,
  point_count INTEGER NOT NULL DEFAULT 0,
  updated_at REAL NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_trips_vin_start ON trips (vin, start_ts DESC);

CREATE TABLE IF NOT EXISTS charges (
  id TEXT PRIMARY KEY,
  vin TEXT NOT NULL,
  source TEXT NOT NULL,
  start_ts REAL NOT NULL,
  end_ts REAL,
  is_dc INTEGER NOT NULL DEFAULT 0,
  start_soc REAL,
  end_soc REAL,
  peak_kw REAL,
  avg_kw REAL,
  energy_kwh REAL,
  duration_s REAL,
  lat REAL,
  lon REAL,
  batt_temp_start_c REAL,
  batt_temp_end_c REAL,
  batt_temp_max_c REAL,
  outside_temp_c REAL,
  cost_try REAL,
  unit_price_try REAL,
  cost_override INTEGER NOT NULL DEFAULT 0,
  currency TEXT NOT NULL DEFAULT 'TRY',
  soh_pct REAL,
  point_count INTEGER NOT NULL DEFAULT 0,
  updated_at REAL NOT NULL,
  cost_updated_at REAL
);
CREATE INDEX IF NOT EXISTS idx_charges_vin_start ON charges (vin, start_ts DESC);

CREATE TABLE IF NOT EXISTS telemetry_1hz (
  vin TEXT NOT NULL,
  ts REAL NOT NULL,
  trip_id TEXT,
  charge_id TEXT,
  lat REAL,
  lon REAL,
  heading REAL,
  altitude_m REAL,
  speed_kmh REAL,
  power_kw REAL,
  soc REAL,
  range_km REAL,
  odometer_km REAL,
  voltage_v REAL,
  current_a REAL,
  batt_temp_c REAL,
  outside_temp_c REAL,
  inside_temp_c REAL,
  consumed_kwh REAL,
  regen_kwh REAL,
  soh_pct REAL,
  tyre_fl_bar REAL,
  tyre_fr_bar REAL,
  tyre_rl_bar REAL,
  tyre_rr_bar REAL,
  tyre_fl_temp_c REAL,
  tyre_fr_temp_c REAL,
  tyre_rl_temp_c REAL,
  tyre_rr_temp_c REAL,
  charging INTEGER,
  is_dc INTEGER,
  drive_mode TEXT,
  regen_level TEXT,
  hvac_setpoint_c REAL,
  ready INTEGER,
  ready_session_id TEXT,
  PRIMARY KEY (vin, ts)
);
CREATE INDEX IF NOT EXISTS idx_t1hz_trip ON telemetry_1hz (trip_id, ts);
CREATE INDEX IF NOT EXISTS idx_t1hz_charge ON telemetry_1hz (charge_id, ts);
"""


class Database:
    def __init__(self, db_path: Path, backup_dir: Path) -> None:
        self.db_path = db_path
        self.backup_dir = backup_dir
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self.backup_dir.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._conn = sqlite3.connect(str(self.db_path), check_same_thread=False, isolation_level=None)
        self._conn.row_factory = sqlite3.Row
        with self._lock:
            self._conn.execute("PRAGMA journal_mode=WAL;")
            self._conn.execute("PRAGMA synchronous=NORMAL;")
            self._conn.execute("PRAGMA foreign_keys=ON;")
            self._conn.execute("PRAGMA busy_timeout=5000;")
            self._conn.executescript(SCHEMA_SQL)
            self._migrate_schema()

    def _migrate_schema(self) -> None:
        veh_cols = {str(r["name"]) for r in self._conn.execute("PRAGMA table_info(vehicles)").fetchall()}
        if "capabilities_json" not in veh_cols:
            self._conn.execute("ALTER TABLE vehicles ADD COLUMN capabilities_json TEXT")

        t1hz_cols = {str(r["name"]) for r in self._conn.execute("PRAGMA table_info(telemetry_1hz)").fetchall()}
        if "ready" not in t1hz_cols:
            self._conn.execute("ALTER TABLE telemetry_1hz ADD COLUMN ready INTEGER")
        if "ready_session_id" not in t1hz_cols:
            self._conn.execute("ALTER TABLE telemetry_1hz ADD COLUMN ready_session_id TEXT")
        self._conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_t1hz_ready_session ON telemetry_1hz (vin, ready_session_id)"
        )
        self._conn.execute(
            "CREATE INDEX IF NOT EXISTS idx_t1hz_ready_latest ON telemetry_1hz (vin, ready_session_id, ts DESC) WHERE trip_id IS NOT NULL"
        )
        # Measurement time is not insertion order: the car can upload old points offline.
        sample_cols = {r["name"] for r in self._conn.execute("PRAGMA table_info(samples)")}
        with self.transaction() as conn:
            if "revision" not in sample_cols:
                conn.execute("ALTER TABLE samples ADD COLUMN revision INTEGER")
                conn.execute("UPDATE samples SET revision = rowid")
            conn.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_samples_revision ON samples(revision)")

        chg_cols = {str(r["name"]) for r in self._conn.execute("PRAGMA table_info(charges)").fetchall()}
        if "cost_updated_at" not in chg_cols:
            self._conn.execute("ALTER TABLE charges ADD COLUMN cost_updated_at REAL")


    def close(self) -> None:
        with self._lock:
            self._conn.close()

    @contextmanager
    def transaction(self) -> Iterator[sqlite3.Connection]:
        with self._lock:
            self._conn.execute("BEGIN IMMEDIATE;")
            try:
                yield self._conn
                self._conn.execute("COMMIT;")
            except Exception:
                self._conn.execute("ROLLBACK;")
                raise

    def query_one(self, sql: str, params: tuple[Any, ...] = ()) -> sqlite3.Row | None:
        with self._lock:
            cur = self._conn.execute(sql, params)
            return cur.fetchone()

    def query_all(self, sql: str, params: tuple[Any, ...] = ()) -> list[sqlite3.Row]:
        with self._lock:
            cur = self._conn.execute(sql, params)
            return cur.fetchall()

    def execute(self, sql: str, params: tuple[Any, ...] = ()) -> int:
        with self._lock:
            cur = self._conn.execute(sql, params)
            return cur.rowcount

    # --- KV ---

    def get_kv(self, key: str, default: str | None = None) -> str | None:
        row = self.query_one("SELECT value FROM kv WHERE key = ?", (key,))
        return str(row["value"]) if row else default

    def set_kv(self, key: str, value: str) -> None:
        self.execute("INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", (key, value))

    def delete_kv(self, key: str) -> None:
        self.execute("DELETE FROM kv WHERE key = ?", (key,))

    def get_json_kv(self, key: str, default: Any = None) -> Any:
        raw = self.get_kv(key)
        if not raw:
            return default
        try:
            return json.loads(raw)
        except json.JSONDecodeError:
            return default

    def set_json_kv(self, key: str, value: Any) -> None:
        self.set_kv(key, json.dumps(value, ensure_ascii=False))

    # --- Users & Sessions ---

    def ensure_admin_user(self, email: str, password: str) -> dict[str, Any]:
        clean_email = email.strip().lower()
        existing = self.query_one("SELECT id, email, is_admin, created_at FROM users WHERE email = ?", (clean_email,))
        if existing:
            return dict(existing)
        if not password:
            raise ValueError("MGT_ADMIN_PASSWORD must be configured when initializing the first admin user.")
        user_id = str(uuid.uuid4())
        now_ms = time.time() * 1000.0
        self.execute(
            "INSERT INTO users (id, email, password_hash, is_admin, created_at) VALUES (?, ?, ?, 1, ?)",
            (user_id, clean_email, hash_password(password), now_ms),
        )
        return {"id": user_id, "email": clean_email, "is_admin": 1, "created_at": now_ms}

    def authenticate_user(self, email: str, password: str) -> dict[str, Any] | None:
        clean_email = email.strip().lower()
        row = self.query_one("SELECT id, email, password_hash, is_admin FROM users WHERE email = ?", (clean_email,))
        if not row:
            return None
        if not verify_password(password, str(row["password_hash"])):
            return None
        return {"id": str(row["id"]), "email": str(row["email"]), "isAdmin": bool(row["is_admin"])}

    def create_session(self, user_id: str, name: str = "MG Takip") -> str:
        raw_token = generate_session_token()
        token_hash = sha256_token(raw_token)
        now_ms = time.time() * 1000.0
        self.execute(
            "INSERT INTO sessions (token_hash, user_id, name, created_at, last_used_at) VALUES (?, ?, ?, ?, ?)",
            (token_hash, user_id, name[:80], now_ms, now_ms),
        )
        return raw_token

    def get_session_user(self, raw_token: str) -> dict[str, Any] | None:
        if not raw_token:
            return None
        token_hash = sha256_token(raw_token)
        row = self.query_one(
            """
            SELECT u.id, u.email, u.is_admin, s.token_hash
            FROM sessions s
            JOIN users u ON u.id = s.user_id
            WHERE s.token_hash = ?
            """,
            (token_hash,),
        )
        if not row:
            return None
        self.execute("UPDATE sessions SET last_used_at = ? WHERE token_hash = ?", (time.time() * 1000.0, token_hash))
        return {"id": str(row["id"]), "email": str(row["email"]), "isAdmin": bool(row["is_admin"])}

    def revoke_session(self, raw_token: str) -> None:
        if not raw_token:
            return
        self.execute("DELETE FROM sessions WHERE token_hash = ?", (sha256_token(raw_token),))

    # --- Device Keys (Write-Only for MG4Control) ---

    def create_device_key(self, label: str, vin: str | None = None) -> dict[str, Any]:
        raw_key, prefix, key_hash = generate_device_key()
        key_id = str(uuid.uuid4())
        now_ms = time.time() * 1000.0
        clean_vin = vin.strip().upper() if vin and vin.strip() else None
        self.execute(
            """
            INSERT INTO device_keys (id, label, key_prefix, key_hash, vin, created_at, revoked)
            VALUES (?, ?, ?, ?, ?, ?, 0)
            """,
            (key_id, (label or "MG4Control").strip()[:80], prefix, key_hash, clean_vin, now_ms),
        )
        return {
            "id": key_id,
            "label": (label or "MG4Control").strip()[:80],
            "keyPrefix": prefix,
            "key": raw_key,
            "vin": clean_vin,
            "createdAt": now_ms,
        }

    def verify_device_key(self, raw_key: str) -> dict[str, Any] | None:
        if not raw_key:
            return None
        key_hash = sha256_token(raw_key)
        row = self.query_one(
            "SELECT id, label, key_prefix, vin, revoked FROM device_keys WHERE key_hash = ? AND revoked = 0",
            (key_hash,),
        )
        if not row:
            return None
        self.execute("UPDATE device_keys SET last_used_at = ? WHERE id = ?", (time.time() * 1000.0, str(row["id"])))
        return {
            "id": str(row["id"]),
            "label": str(row["label"]),
            "keyPrefix": str(row["key_prefix"]),
            "vin": str(row["vin"]) if row["vin"] else None,
        }

    def list_device_keys(self) -> list[dict[str, Any]]:
        rows = self.query_all(
            "SELECT id, label, key_prefix, vin, created_at, last_used_at, revoked FROM device_keys ORDER BY created_at DESC"
        )
        return [
            {
                "id": str(r["id"]),
                "label": str(r["label"]),
                "keyPrefix": str(r["key_prefix"]),
                "vin": r["vin"],
                "createdAt": r["created_at"],
                "lastUsedAt": r["last_used_at"],
                "revoked": bool(r["revoked"]),
            }
            for r in rows
        ]

    def revoke_device_key(self, key_id: str) -> bool:
        changed = self.execute("UPDATE device_keys SET revoked = 1 WHERE id = ?", (key_id,))
        return changed > 0

    # --- Vehicles & Samples ---

    @staticmethod
    def _vehicle_row_to_dict(r: sqlite3.Row) -> dict[str, Any]:
        raw_cap = r["capabilities_json"] if "capabilities_json" in r.keys() else None
        caps: dict[str, Any] | None = None
        if raw_cap:
            try:
                parsed = json.loads(str(raw_cap))
                if isinstance(parsed, dict):
                    caps = parsed
            except json.JSONDecodeError:
                caps = None
        return {
            "vin": str(r["vin"]),
            "name": r["name"],
            "brand": r["brand"],
            "model": r["model"],
            "modelYear": r["model_year"],
            "colour": r["colour"],
            "series": r["series"],
            "batteryCapacityKwh": r["battery_capacity_kwh"],
            "capabilities": caps,
            "active": int(r["active"]),
        }

    def upsert_vehicle(self, data: dict[str, Any]) -> None:
        vin = str(data.get("vin") or "").strip().upper()
        if not vin:
            return
        existing = self.query_one("SELECT * FROM vehicles WHERE vin = ?", (vin,))

        def pick(key: str, alt: str | None = None) -> Any:
            val = data.get(key)
            if val is None and alt:
                val = data.get(alt)
            if val is None and existing and key in existing.keys():
                return existing[key]
            return val

        raw_caps = data.get("capabilities")
        caps_json: str | None
        if isinstance(raw_caps, dict):
            caps_json = json.dumps(raw_caps, ensure_ascii=False)
        elif isinstance(data.get("capabilities_json"), str) and str(data["capabilities_json"]).strip():
            caps_json = str(data["capabilities_json"])
        elif existing and "capabilities_json" in existing.keys():
            caps_json = existing["capabilities_json"]
        else:
            caps_json = None

        self.execute(
            """
            INSERT OR REPLACE INTO vehicles (
              vin, name, brand, model, model_year, colour, series,
              battery_capacity_kwh, capabilities_json, active
            )
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                vin,
                pick("name"),
                pick("brand", "brandName"),
                pick("model", "modelName"),
                pick("model_year", "modelYear"),
                pick("colour", "colorName"),
                pick("series"),
                pick("battery_capacity_kwh", "batteryCapacityKwh"),
                caps_json,
                int(pick("active") if pick("active") is not None else 1),
            ),
        )

    def update_vehicle_name(self, vin: str, name: str | None) -> dict[str, Any] | None:
        clean_vin = str(vin or "").strip().upper()
        if not clean_vin:
            return None
        existing = self.query_one("SELECT * FROM vehicles WHERE vin = ?", (clean_vin,))
        if not existing:
            return None
        cleaned = (name or "").strip()[:40]
        db_name = cleaned if cleaned else None
        self.execute("UPDATE vehicles SET name = ? WHERE vin = ?", (db_name, clean_vin))
        updated = self.query_one("SELECT * FROM vehicles WHERE vin = ?", (clean_vin,))
        return self._vehicle_row_to_dict(updated) if updated else None

    def list_vehicles(self) -> list[dict[str, Any]]:
        rows = self.query_all("SELECT * FROM vehicles WHERE active = 1 ORDER BY vin ASC")
        return [self._vehicle_row_to_dict(r) for r in rows]

    def upsert_sample(self, sample: dict[str, Any]) -> None:
        vin = str(sample.get("vin") or "").strip().upper()
        ts = float(sample.get("ts") or 0)
        source = str(sample.get("source") or "live")
        if not vin or ts <= 0:
            return
        sample["vin"] = vin
        sample["ts"] = ts
        sample["source"] = source
        payload = json.dumps(sample, ensure_ascii=False)
        self.execute(
            """INSERT OR REPLACE INTO samples (vin, ts, source, json, revision)
               VALUES (?, ?, ?, ?, (SELECT COALESCE(MAX(revision), 0) + 1 FROM samples))""",
            (vin, ts, source, payload),
        )

    def merge_minute(self, start: float, sample: dict[str, Any]) -> None:
        """Called in the ingest transaction. Never replace a simultaneous iSmart row."""
        vin = sample["vin"]
        old = self.query_all(
            "SELECT ts, json FROM samples WHERE vin=? AND ts>=? AND ts<? AND source='mg4control'",
            (vin, start, start + 60000),
        )
        times = sample["sensorTs"]
        for row in old:
            prev = json.loads(row["json"])
            sample["ts"] = max(sample["ts"], prev["ts"])
            for key, value in prev.items():
                if key in ("ts", "vin", "source", "sensorTs") or value is None:
                    continue
                when = prev.get("sensorTs", {}).get(key, prev["ts"])
                if when > times.get(key, 0):
                    sample[key], times[key] = value, when
        if sample.get("charging") == 0:
            for key in ("chargingCurrentA", "chargingVoltageV", "chargingPowerKw"):
                sample.pop(key, None)
                times.pop(key, None)
        if len(old) == 1 and json.loads(old[0]["json"]) == sample:
            return
        # Allocate the revision before removing the previous maximum.
        rev = self.query_one("SELECT COALESCE(MAX(revision),0)+1 AS n FROM samples")["n"]
        self.execute("DELETE FROM samples WHERE vin=? AND ts>=? AND ts<? AND source='mg4control'",
                     (vin, start, start + 60000))
        key = sample["ts"]
        while self.query_one("SELECT 1 FROM samples WHERE vin=? AND ts=?", (vin, key)):
            if key >= start + 60000 or not math.isfinite(key):
                raise ValueError("Invalid timestamp")
            key = math.nextafter(key, math.inf)
        self.execute("INSERT INTO samples (vin,ts,source,json,revision) VALUES (?,?,?,?,?)",
                     (vin, key, "mg4control", json.dumps(sample, ensure_ascii=False), rev))

    def sync_page(self, cursor: str | None, limit: int) -> tuple[list[dict[str, Any]], str, bool]:
        # Seed a new client with the most recent measurements, then stream writes.
        if not cursor or not cursor.startswith("r:"):
            with self._lock:
                top = self.query_one("SELECT COALESCE(MAX(revision), 0) AS rev FROM samples")
                return self.list_samples_since(limit=limit), f"r:{top['rev']}", False
        rev = int(cursor[2:])
        rows = self.query_all(
            "SELECT revision, json FROM samples WHERE revision > ? ORDER BY revision LIMIT ?",
            (rev, limit + 1),
        )
        page = rows[:limit]
        return ([json.loads(row["json"]) for row in page],
                f"r:{page[-1]['revision'] if page else rev}", len(rows) > limit)

    def list_samples_since(self, since_ms: float | None = None, limit: int = 500) -> list[dict[str, Any]]:
        if since_ms is not None and since_ms > 0:
            rows = self.query_all(
                "SELECT json FROM samples WHERE ts > ? ORDER BY ts ASC LIMIT ?",
                (since_ms, limit),
            )
        else:
            rows = self.query_all(
                "SELECT json FROM (SELECT json, ts FROM samples ORDER BY ts DESC LIMIT ?) ORDER BY ts ASC",
                (limit,),
            )
        out: list[dict[str, Any]] = []
        for r in rows:
            try:
                out.append(json.loads(str(r["json"])))
            except json.JSONDecodeError:
                continue
        return out

    def latest_sample(self, vin: str) -> dict[str, Any] | None:
        row = self.query_one("SELECT json FROM samples WHERE vin = ? ORDER BY ts DESC LIMIT 1", (vin.upper(),))
        if not row:
            return None
        try:
            return json.loads(str(row["json"]))
        except json.JSONDecodeError:
            return None

    def latest_sample_field(self, vin: str, field: str, scan_limit: int = 50) -> Any:
        rows = self.query_all(
            "SELECT json FROM samples WHERE vin = ? ORDER BY ts DESC LIMIT ?",
            (vin.upper(), scan_limit),
        )
        for r in rows:
            try:
                obj = json.loads(str(r["json"]))
            except json.JSONDecodeError:
                continue
            if isinstance(obj, dict) and obj.get(field) is not None:
                return obj[field]
        return None

    def latest_1hz_ts(self, vin: str) -> float | None:
        row = self.query_one("SELECT MAX(ts) AS max_ts FROM telemetry_1hz WHERE vin = ?", (vin.upper(),))
        if not row or row["max_ts"] is None:
            return None
        return float(row["max_ts"])

    # --- Hot Backup ---

    def create_backup(self, retain_count: int = 7) -> Path:
        self.backup_dir.mkdir(parents=True, exist_ok=True)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
        tmp_sqlite = self.backup_dir / f".tmp-{stamp}.sqlite"
        gz_path = self.backup_dir / f"mgtakip-{stamp}.sqlite.gz"

        with self._lock:
            dst = sqlite3.connect(str(tmp_sqlite))
            try:
                self._conn.backup(dst)
            finally:
                dst.close()

        try:
            with tmp_sqlite.open("rb") as src_f, gzip.open(gz_path, "wb", compresslevel=6) as dst_f:
                shutil.copyfileobj(src_f, dst_f)
        finally:
            tmp_sqlite.unlink(missing_ok=True)

        backups = sorted(self.backup_dir.glob("mgtakip-*.sqlite.gz"), key=lambda p: p.stat().st_mtime, reverse=True)
        for old in backups[retain_count:]:
            old.unlink(missing_ok=True)
        return gz_path

    def list_backups(self) -> list[dict[str, Any]]:
        if not self.backup_dir.exists():
            return []
        files = sorted(self.backup_dir.glob("mgtakip-*.sqlite.gz"), key=lambda p: p.stat().st_mtime, reverse=True)
        return [
            {
                "filename": f.name,
                "size": f.stat().st_size,
                "createdAt": f.stat().st_mtime * 1000.0,
            }
            for f in files
        ]
