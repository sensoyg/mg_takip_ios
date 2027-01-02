from __future__ import annotations

import time
from typing import Any

from .config import ServerConfig
from .db import Database


def get_tariffs(db: Database, cfg: ServerConfig) -> dict[str, float]:
    stored = db.get_json_kv("server.settings") or {}
    ac = float(stored.get("acPriceTry") if stored.get("acPriceTry") is not None else cfg.ac_price_try)
    dc = float(stored.get("dcPriceTry") if stored.get("dcPriceTry") is not None else cfg.dc_price_try)
    return {"acPriceTry": max(0.0, ac), "dcPriceTry": max(0.0, dc)}


def get_tariffs_meta(db: Database, cfg: ServerConfig) -> dict[str, float]:
    stored = db.get_json_kv("server.settings") or {}
    tariffs = get_tariffs(db, cfg)
    raw_ts = stored.get("tariffsUpdatedAt")
    try:
        updated_at = float(raw_ts) if raw_ts is not None else 0.0
    except (TypeError, ValueError):
        updated_at = 0.0
    if not (updated_at >= 0.0 and updated_at == updated_at):
        updated_at = 0.0
    return {
        "acPriceTry": tariffs["acPriceTry"],
        "dcPriceTry": tariffs["dcPriceTry"],
        "updatedAt": updated_at,
    }


def default_charge_unit_price(db: Database, cfg: ServerConfig, is_dc: bool) -> float:
    tariffs = get_tariffs(db, cfg)
    return tariffs["dcPriceTry"] if is_dc else tariffs["acPriceTry"]


def compute_weighted_energy_price(db: Database, cfg: ServerConfig, vin: str, window: int = 10,
                                  *, at_ms: float | None = None) -> float:
    rows = db.query_all(
        """
        SELECT energy_kwh, cost_try
        FROM charges
        WHERE vin = ? AND energy_kwh IS NOT NULL AND energy_kwh > 0.2
          AND (cost_try > 0 OR (cost_try = 0 AND cost_override = 1))
          AND start_ts <= ? AND COALESCE(end_ts, start_ts) <= ?
        ORDER BY start_ts DESC
        LIMIT ?
        """,
        (vin.upper(), at_ms if at_ms is not None else float("inf"),
         at_ms if at_ms is not None else float("inf"), window),
    )
    total_kwh = sum(float(r["energy_kwh"]) for r in rows)
    total_cost = sum(float(r["cost_try"]) for r in rows)
    if total_kwh > 0:
        return round(total_cost / total_kwh, 4)
    return default_charge_unit_price(db, cfg, is_dc=False)


def recalculate_weighted_trips(db: Database, cfg: ServerConfig, vin: str, *, since_ms: float = 0) -> int:
    rows = db.query_all(
        """
        SELECT id, net_kwh, start_ts, unit_price_try, cost_try
        FROM trips
        WHERE vin = ? AND start_ts >= ? AND (cost_source IS NULL OR cost_source = 'weighted_avg')
          AND net_kwh IS NOT NULL AND net_kwh > 0
        """,
        (vin.upper(), since_ms),
    )
    now_ms = time.time() * 1000.0
    updated = 0
    with db.transaction() as conn:
        for r in rows:
            price = compute_weighted_energy_price(db, cfg, vin, at_ms=float(r["start_ts"]))
            cost = round(float(r["net_kwh"]) * price, 2)
            if r["unit_price_try"] == price and r["cost_try"] == cost:
                continue
            conn.execute(
                "UPDATE trips SET cost_try = ?, unit_price_try = ?, cost_source = 'weighted_avg', updated_at = ? WHERE id = ?",
                (cost, price, now_ms, str(r["id"])),
            )
            updated += 1
    return updated


def apply_charge_cost(
    db: Database,
    cfg: ServerConfig,
    charge_id: str,
    *,
    cost_try: float | None = None,
    unit_price_try: float | None = None,
    currency: str | None = None,
    updated_at_ms: float | None = None,
    clear_override: bool = False,
) -> dict[str, Any] | None:
    row = db.query_one("SELECT * FROM charges WHERE id = ?", (charge_id,))
    if not row:
        return None
    energy = float(row["energy_kwh"] or 0.0)
    now_ms = time.time() * 1000.0
    effective_cost_ts = float(updated_at_ms) if (updated_at_ms is not None and updated_at_ms > 0) else now_ms

    if clear_override:
        default_unit = default_charge_unit_price(db, cfg, bool(row["is_dc"]))
        final_cost = round(energy * default_unit, 2) if energy > 0 else 0.0
        db.execute(
            """
            UPDATE charges
            SET cost_try = ?, unit_price_try = ?, cost_override = 0, currency = ?, updated_at = ?, cost_updated_at = ?
            WHERE id = ?
            """,
            (final_cost, default_unit, (currency or "TRY").upper(), now_ms, effective_cost_ts, charge_id),
        )
        recalculate_weighted_trips(db, cfg, str(row["vin"]), since_ms=float(row["start_ts"]))
        updated = db.query_one("SELECT * FROM charges WHERE id = ?", (charge_id,))
        return dict(updated) if updated else None

    final_cost = cost_try
    final_unit = unit_price_try

    if final_cost is not None and final_cost >= 0:
        if (final_unit is None or final_unit <= 0) and energy > 0:
            final_unit = round(final_cost / energy, 4)
    elif final_unit is not None and final_unit >= 0:
        if energy > 0:
            final_cost = round(final_unit * energy, 2)
    else:
        return dict(row)

    db.execute(
        """
        UPDATE charges
        SET cost_try = ?, unit_price_try = ?, cost_override = 1, currency = ?, updated_at = ?, cost_updated_at = ?
        WHERE id = ?
        """,
        (
            final_cost,
            final_unit,
            (currency or str(row["currency"] or "TRY")).upper(),
            now_ms,
            effective_cost_ts,
            charge_id,
        ),
    )
    recalculate_weighted_trips(db, cfg, str(row["vin"]), since_ms=float(row["start_ts"]))
    updated = db.query_one("SELECT * FROM charges WHERE id = ?", (charge_id,))
    return dict(updated) if updated else None


def charge_override_dict(row: Any) -> dict[str, Any]:
    raw_cost_ts = row["cost_updated_at"]
    fallback_ts = row["updated_at"] if row["cost_override"] else 0.0
    updated_at = float(raw_cost_ts if raw_cost_ts is not None and float(raw_cost_ts) > 0 else (fallback_ts or 0.0))
    return {
        "chargeId": str(row["id"]),
        "startTs": float(row["start_ts"]),
        "endTs": float(row["end_ts"]) if row["end_ts"] is not None else None,
        "isDc": bool(row["is_dc"]),
        "unitPriceTry": float(row["unit_price_try"]) if row["unit_price_try"] is not None else None,
        "costTry": float(row["cost_try"]) if row["cost_try"] is not None else None,
        "costOverride": bool(row["cost_override"]),
        "updatedAt": updated_at,
    }


def _finite_float_in(raw: Any, lo: float, hi: float) -> float | None:
    if isinstance(raw, bool) or raw is None:
        return None
    try:
        v = float(raw)
    except (TypeError, ValueError):
        return None
    if v != v or v < lo or v > hi:
        return None
    return v


def _positive_ts(raw: Any) -> float | None:
    if isinstance(raw, bool) or raw is None:
        return None
    try:
        v = float(raw)
    except (TypeError, ValueError):
        return None
    if v != v or v <= 0:
        return None
    return v * 1000.0 if v < 1e12 else v


def sync_pricing_from_device(
    db: Database,
    cfg: ServerConfig,
    vin: str | None,
    payload: dict[str, Any],
) -> tuple[bool, dict[str, Any]]:
    """Bidirectional Last-Write-Wins pricing sync between MG4Control and the server."""
    import math

    changed = False
    tariffs_changed = False
    vin_up = vin.strip().upper() if isinstance(vin, str) and vin.strip() else None

    # 1. Tariffs LWW — ignore unedited defaults (updatedAt <= 0)
    raw_tariffs = payload.get("tariffs")
    if isinstance(raw_tariffs, dict):
        inc_ts = _positive_ts(raw_tariffs.get("updatedAt"))
        if inc_ts is not None and math.isfinite(inc_ts):
            meta = get_tariffs_meta(db, cfg)
            if inc_ts > meta["updatedAt"]:
                raw_ac = raw_tariffs.get("acPriceTry")
                if raw_ac is None:
                    raw_ac = raw_tariffs.get("acPrice")
                raw_dc = raw_tariffs.get("dcPriceTry")
                if raw_dc is None:
                    raw_dc = raw_tariffs.get("dcPrice")
                ac_val = _finite_float_in(raw_ac, 0.0, 500.0)
                dc_val = _finite_float_in(raw_dc, 0.0, 500.0)
                if ac_val is not None or dc_val is not None:
                    stored = db.get_json_kv("server.settings") or {}
                    if ac_val is not None:
                        stored["acPriceTry"] = round(ac_val, 4)
                    if dc_val is not None:
                        stored["dcPriceTry"] = round(dc_val, 4)
                    stored["tariffsUpdatedAt"] = inc_ts
                    db.set_json_kv("server.settings", stored)
                    tariffs_changed = True
                    changed = True

    # 2. Per-charge overrides LWW
    raw_overrides = payload.get("chargeOverrides")
    if isinstance(raw_overrides, list):
        for item in raw_overrides[:200]:
            if not isinstance(item, dict):
                continue
            start_ts = _positive_ts(item.get("startTs"))
            inc_ts = _positive_ts(item.get("updatedAt"))
            if start_ts is None or inc_ts is None:
                continue
            if vin_up:
                row = db.query_one(
                    """
                    SELECT id, cost_updated_at, cost_override
                    FROM charges
                    WHERE vin = ? AND ABS(start_ts - ?) <= 120000
                    ORDER BY ABS(start_ts - ?) ASC
                    LIMIT 1
                    """,
                    (vin_up, start_ts, start_ts),
                )
            else:
                row = db.query_one(
                    """
                    SELECT id, cost_updated_at, cost_override
                    FROM charges
                    WHERE ABS(start_ts - ?) <= 120000
                    ORDER BY ABS(start_ts - ?) ASC
                    LIMIT 1
                    """,
                    (start_ts, start_ts),
                )
            if not row:
                continue
            existing_ts = float(row["cost_updated_at"] or 0.0)
            if inc_ts <= existing_ts:
                continue
            clear_flag = bool(item.get("clear"))
            unit_raw = item.get("unitPriceTry")
            if unit_raw is None:
                unit_raw = item.get("unitPrice")
            cost_raw = item.get("costTry")
            if cost_raw is None:
                cost_raw = item.get("cost")
            unit_val = _finite_float_in(unit_raw, 0.0, 500.0)
            cost_val = _finite_float_in(cost_raw, 0.0, 100000.0)

            if clear_flag or (unit_val is None and cost_val is None):
                apply_charge_cost(
                    db,
                    cfg,
                    str(row["id"]),
                    updated_at_ms=inc_ts,
                    clear_override=True,
                )
                changed = True
            else:
                apply_charge_cost(
                    db,
                    cfg,
                    str(row["id"]),
                    cost_try=cost_val,
                    unit_price_try=unit_val,
                    currency="TRY",
                    updated_at_ms=inc_ts,
                )
                changed = True

    if tariffs_changed:
        for v in db.list_vehicles():
            recalculate_weighted_trips(db, cfg, v["vin"])

    cutoff_ms = time.time() * 1000.0 - 180.0 * 86_400_000.0
    if vin_up:
        rows = db.query_all(
            """
            SELECT * FROM charges
            WHERE vin = ? AND start_ts >= ?
              AND ((cost_updated_at IS NOT NULL AND cost_updated_at > 0) OR cost_override = 1)
            ORDER BY start_ts DESC
            LIMIT 200
            """,
            (vin_up, cutoff_ms),
        )
    else:
        rows = db.query_all(
            """
            SELECT * FROM charges
            WHERE start_ts >= ?
              AND ((cost_updated_at IS NOT NULL AND cost_updated_at > 0) OR cost_override = 1)
            ORDER BY start_ts DESC
            LIMIT 200
            """,
            (cutoff_ms,),
        )

    return changed, {
        "ok": True,
        "tariffs": get_tariffs_meta(db, cfg),
        "chargeOverrides": [charge_override_dict(r) for r in rows],
        "serverTime": time.time() * 1000.0,
    }
