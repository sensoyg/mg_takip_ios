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
) -> dict[str, Any] | None:
    row = db.query_one("SELECT * FROM charges WHERE id = ?", (charge_id,))
    if not row:
        return None
    energy = float(row["energy_kwh"] or 0.0)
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

    now_ms = time.time() * 1000.0
    db.execute(
        """
        UPDATE charges
        SET cost_try = ?, unit_price_try = ?, cost_override = 1, currency = ?, updated_at = ?
        WHERE id = ?
        """,
        (final_cost, final_unit, (currency or str(row["currency"] or "TRY")).upper(), now_ms, charge_id),
    )
    recalculate_weighted_trips(db, cfg, str(row["vin"]), since_ms=float(row["start_ts"]))
    updated = db.query_one("SELECT * FROM charges WHERE id = ?", (charge_id,))
    return dict(updated) if updated else None
