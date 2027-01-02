from __future__ import annotations

import asyncio
import logging
import time
from datetime import datetime
from typing import Any
from zoneinfo import ZoneInfo

from .config import ServerConfig
from .db import Database
from .saic.client import SaicClient, SaicError
from .security import SecretBox

logger = logging.getLogger("mgtakip.poller")


class AdaptivePoller:
    """12V-friendly background poller that yields whenever MG4Control is streaming live data."""

    def __init__(self, db: Database, box: SecretBox, cfg: ServerConfig, live_hub: Any | None = None) -> None:
        self.db = db
        self.box = box
        self.cfg = cfg
        self.live_hub = live_hub
        self._wake = asyncio.Event()
        self._pending_vins: set[str] = set()
        self._task: asyncio.Task[None] | None = None
        self._followup_tasks: dict[str, asyncio.Task[None]] = {}
        self._capabilities_checked: set[str] = set()
        self._last_poll_at: dict[str, float] = {}
        self.last_status: dict[str, Any] = {
            "running": False,
            "lastCycleAt": None,
            "nextPollAt": None,
            "paused": False,
            "lastError": None,
            "skippedLive": False,
        }

    def build_client(self) -> SaicClient | None:
        acct = self.db.get_json_kv("ismart.account")
        if not isinstance(acct, dict) or not acct.get("username"):
            return None
        password = self.box.decrypt(self.db.get_kv("ismart.password.enc", "") or "")
        if not password:
            return None
        token = self.box.decrypt(self.db.get_kv("ismart.token.enc", "") or "")

        def on_token(tok: str, expires_at_ms: float) -> None:
            self.db.set_kv("ismart.token.enc", self.box.encrypt(tok))
            cur = self.db.get_json_kv("ismart.account") or {}
            cur["tokenExpiresAt"] = expires_at_ms
            cur["status"] = "ok"
            cur["lastError"] = None
            self.db.set_json_kv("ismart.account", cur)

        return SaicClient(
            region=str(acct.get("region") or "TR"),
            username=str(acct["username"]),
            password=password,
            username_is_email=bool(acct.get("usernameIsEmail", True)),
            phone_country_code=acct.get("phoneCountryCode"),
            token=token,
            on_token_updated=on_token,
        )

    def start(self) -> None:
        if self._task is None or self._task.done():
            self.last_status["running"] = True
            self._task = asyncio.create_task(self._loop(), name="mgt-adaptive-poller")

    async def stop(self) -> None:
        self.last_status["running"] = False
        followup_tasks = list(self._followup_tasks.values())
        self._followup_tasks.clear()
        for task in followup_tasks:
            task.cancel()
        for task in followup_tasks:
            try:
                await task
            except asyncio.CancelledError:
                pass
        if self._task:
            self._task.cancel()
            try:
                await self._task
            except asyncio.CancelledError:
                pass
            self._task = None

    def trigger_poll_now(self, vin: str | None = None) -> None:
        if vin:
            self._pending_vins.add(vin.upper())
        self._wake.set()

    def schedule_post_command_polls(self, vin: str, delays: tuple[float, ...] = (6.0, 15.0, 26.0)) -> None:
        vin_up = vin.strip().upper()
        if not vin_up:
            return
        try:
            loop = asyncio.get_running_loop()
        except RuntimeError:
            return

        existing = self._followup_tasks.pop(vin_up, None)
        if existing and not existing.done():
            existing.cancel()

        async def _run() -> None:
            try:
                elapsed = 0.0
                for delay in delays:
                    wait_s = max(0.0, float(delay) - elapsed)
                    elapsed = float(delay)
                    if wait_s > 0:
                        await asyncio.sleep(wait_s)
                    await self.poll_once(force=True, only_vins={vin_up})
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                logger.warning("Post-command verification poll failed for %s: %s", vin_up, exc)
            finally:
                if self._followup_tasks.get(vin_up) is task:
                    self._followup_tasks.pop(vin_up, None)

        task = loop.create_task(_run(), name=f"mgt-verify-{vin_up[-6:]}")
        self._followup_tasks[vin_up] = task

    def _charging_interval_sec(self) -> int:
        settings = self.db.get_json_kv("server.settings") or {}
        raw = settings.get("pollChargingMin")
        charging_min = max(2, min(60, int(raw if raw is not None else self.cfg.poll_charging_min)))
        return charging_min * 60

    def _current_interval_sec(self) -> int:
        try:
            tz = ZoneInfo(self.cfg.timezone)
        except Exception:
            tz = ZoneInfo("UTC")
        hour = datetime.now(tz).hour
        is_night = 0 <= hour < 7
        settings = self.db.get_json_kv("server.settings") or {}
        idle_min = max(5, int(settings.get("pollIdleMin") or self.cfg.poll_idle_min))
        night_min = max(15, int(settings.get("pollNightMin") or self.cfg.poll_night_min))
        return (night_min if is_night else idle_min) * 60

    def _is_vehicle_charging(self, vin: str, now_ms: float) -> bool:
        sample = self.db.latest_sample(vin)
        row_1hz = self.db.query_one(
            "SELECT ts, charging FROM telemetry_1hz WHERE vin = ? ORDER BY ts DESC LIMIT 1",
            (vin,),
        )
        s_ts = float(sample["ts"]) if sample and sample.get("ts") else 0.0
        s_chg = sample.get("charging") if sample else None
        h_ts = float(row_1hz["ts"]) if row_1hz and row_1hz["ts"] else 0.0
        h_chg = row_1hz["charging"] if row_1hz else None

        if h_ts > s_ts:
            chg = h_chg if h_chg is not None else s_chg
            newest_ts = h_ts if h_chg is not None else s_ts
        else:
            chg = s_chg if s_chg is not None else h_chg
            newest_ts = s_ts if s_chg is not None else h_ts

        if chg != 1 or newest_ts <= 0:
            return False
        # Guard against stale stuck charging=1 values (> 6 hours old)
        return (now_ms - newest_ts) <= 6.0 * 3600.0 * 1000.0

    def _interval_for_vehicle_sec(self, vin: str, now_ms: float) -> int:
        if self._is_vehicle_charging(vin, now_ms):
            return self._charging_interval_sec()
        return self._current_interval_sec()

    async def poll_once(self, *, force: bool = False, only_vins: set[str] | None = None) -> dict[str, Any]:
        settings = self.db.get_json_kv("server.settings") or {}
        paused = bool(settings.get("dataPaused", False))
        if paused and not force:
            self.last_status.update(
                {
                    "paused": True,
                    "nextPollAt": None,
                    "skippedLive": False,
                }
            )
            return {"ok": True, "paused": True, "polled": 0, "skipped": 0, "error": None}

        client = self.build_client()
        if client is None:
            return {"ok": False, "reason": "no_ismart"}

        vehicles = self.db.list_vehicles()
        if only_vins:
            vehicles = [v for v in vehicles if v["vin"] in only_vins]
        if not vehicles:
            return {"ok": False, "reason": "no_vehicles"}

        missing_caps = [
            v["vin"]
            for v in vehicles
            if v.get("capabilities") is None and v["vin"] not in self._capabilities_checked
        ]
        if missing_caps and hasattr(client, "list_vehicles"):
            for mvin in missing_caps:
                self._capabilities_checked.add(mvin)
            try:
                discovered = await client.list_vehicles()
                if isinstance(discovered, list):
                    for item in discovered:
                        if isinstance(item, dict):
                            self.db.upsert_vehicle(item)
            except SaicError as err:
                logger.warning("Capability backfill failed: %s", err)
            except Exception as exc:
                logger.warning("Unexpected capability backfill error: %s", exc)

        now_ms = time.time() * 1000.0
        active_window_ms = (
            max(1, int(settings.get("mg4controlActiveWindowMin") or self.cfg.mg4control_active_window_min)) * 60_000.0
        )
        default_interval_sec = self._current_interval_sec()
        next_poll_candidates: list[float] = []
        polled = 0
        skipped = 0
        last_err: str | None = None

        for vehicle in vehicles:
            vin = vehicle["vin"]
            interval_sec = self._interval_for_vehicle_sec(vin, now_ms)
            if not force:
                if self.live_hub is not None and self.live_hub.is_vehicle_connected(vin):
                    skipped += 1
                    next_poll_candidates.append(now_ms + interval_sec * 1000.0)
                    continue
                latest_1hz = self.db.latest_1hz_ts(vin)
                if latest_1hz and (now_ms - latest_1hz) <= active_window_ms:
                    skipped += 1
                    next_poll_candidates.append(now_ms + interval_sec * 1000.0)
                    continue
                last_p = self._last_poll_at.get(vin, 0.0)
                if last_p and (now_ms - last_p) < interval_sec * 1000.0 * 0.9:
                    next_poll_candidates.append(last_p + interval_sec * 1000.0)
                    continue
            try:
                sample = await client.fetch_status_and_charging(vin)
                self.db.upsert_sample(sample)
                self._last_poll_at[vin] = now_ms
                polled += 1
                acct = self.db.get_json_kv("ismart.account") or {}
                acct["status"] = "ok"
                acct["lastError"] = None
                self.db.set_json_kv("ismart.account", acct)
                post_interval = self._interval_for_vehicle_sec(vin, now_ms)
                next_poll_candidates.append(now_ms + post_interval * 1000.0)
            except SaicError as err:
                last_err = str(err)
                logger.warning("SAIC poll failed for %s: %s", vin, err)
                next_poll_candidates.append(now_ms + interval_sec * 1000.0)
                if err.auth_failed:
                    acct = self.db.get_json_kv("ismart.account") or {}
                    acct["status"] = "auth_failed"
                    acct["lastError"] = str(err)
                    self.db.set_json_kv("ismart.account", acct)
                    break

        next_poll_at = None if paused else (min(next_poll_candidates) if next_poll_candidates else (now_ms + default_interval_sec * 1000.0))
        self.last_status.update(
            {
                "lastCycleAt": now_ms,
                "nextPollAt": next_poll_at,
                "paused": paused,
                "lastError": last_err,
                "skippedLive": skipped > 0 and polled == 0,
            }
        )
        return {"ok": last_err is None, "paused": paused, "polled": polled, "skipped": skipped, "error": last_err}

    async def _loop(self) -> None:
        while True:
            try:
                forced = bool(self._pending_vins)
                target_vins = set(self._pending_vins) if forced else None
                self._pending_vins.clear()
                if forced:
                    await asyncio.sleep(2.0)
                await self.poll_once(force=forced, only_vins=target_vins)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                logger.exception("Unexpected poller error: %s", exc)
                self.last_status["lastError"] = str(exc)

            self._wake.clear()
            settings = self.db.get_json_kv("server.settings") or {}
            paused = bool(settings.get("dataPaused", False))
            if paused:
                self.last_status["paused"] = True
                self.last_status["nextPollAt"] = None
                timeout = 300.0
            else:
                now_ms = time.time() * 1000.0
                vehicles = self.db.list_vehicles()
                any_charging = any(self._is_vehicle_charging(v["vin"], now_ms) for v in vehicles)
                intervals = [self._interval_for_vehicle_sec(v["vin"], now_ms) for v in vehicles]
                min_interval = min(intervals) if intervals else self._current_interval_sec()
                timeout = min(60.0, float(min_interval)) if any_charging else float(min(300, max(60, min_interval)))
                if self.last_status.get("nextPollAt") is None:
                    self.last_status["nextPollAt"] = now_ms + min_interval * 1000.0
                self.last_status["paused"] = False
            try:
                await asyncio.wait_for(self._wake.wait(), timeout=timeout)
            except asyncio.TimeoutError:
                pass
