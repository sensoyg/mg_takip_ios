import { beforeEach, describe, expect, it, vi } from 'vitest';
import type { Sample } from '../src/core/types';

function makeLocalStorage() {
  const map = new Map<string, string>();
  return {
    getItem: (k: string) => map.get(k) ?? null,
    setItem: (k: string, v: string) => {
      map.set(k, v);
    },
    removeItem: (k: string) => {
      map.delete(k);
    },
    clear: () => map.clear(),
  };
}

function makeSample(overrides: Partial<Sample> = {}): Sample {
  return {
    id: 1,
    vin: 'TESTVIN001',
    ts: Date.now(),
    source: 'live',
    statusTs: null,
    soc: 75,
    rangeKm: 300,
    fuelPct: null,
    fuelRangeKm: null,
    odometerKm: 12000,
    auxV: 12.6,
    extTempC: 15,
    intTempC: 18,
    tyreFlBar: 2.5,
    tyreFrBar: 2.5,
    tyreRlBar: 2.4,
    tyreRrBar: 2.5,
    locked: 1,
    doorsOpen: 0,
    windowsOpen: 0,
    doorsOpenMask: 0,
    windowsOpenMask: 0,
    bonnetOpen: 0,
    bootOpen: 0,
    sunroofOpen: 0,
    handbrake: 1,
    engineOn: 0,
    powerMode: 0,
    speedKmh: 0,
    journeyId: null,
    journeyDistanceKm: null,
    climateOn: 0,
    seatHeatLeft: 0,
    seatHeatRight: 0,
    steeringHeat: 0,
    charging: 0,
    chargeCode: 0,
    gunConnected: 1,
    chargingPowerKw: 0,
    chargingVoltageV: null,
    chargingCurrentA: null,
    chargeAcVoltageV: null,
    chargeAcCurrentA: null,
    chargeRequestedCurrentA: null,
    chargeCurrentLimitA: 16,
    batteryHeat: 0,
    chargeRemainingMin: null,
    targetSoc: 80,
    chargingDurationMin: null,
    mileageSinceChargeKm: null,
    energySinceChargeKwh: null,
    batteryCapacityKwh: 64,
    lat: null,
    lon: null,
    bytes: 0,
    ...overrides,
  };
}

describe('iOS local notification rules', () => {
  beforeEach(() => {
    vi.resetModules();
    vi.stubGlobal('localStorage', makeLocalStorage());
    vi.stubGlobal('window', { Capacitor: undefined });
  });

  it('fires chargeComplete once when charging stops and respects prefs toggle', async () => {
    const mod = await import('../src/local/notifications');
    const prev = makeSample({ charging: 1, soc: 78 });
    const next = makeSample({ charging: 0, soc: 80, rangeKm: 325 });
    const first = mod.evaluateSampleNotification('TESTVIN001', 'MG4', prev, next, 80, 1000);
    expect(first.chargeComplete).toBe(true);
    expect(first.alerts[0]?.body).toContain('%80');

    // Duplicate on same cycle is suppressed.
    const dup = mod.evaluateSampleNotification('TESTVIN001', 'MG4', prev, next, 80, 2000);
    expect(dup.chargeComplete).toBe(false);

    // Re-arms when charging starts again below target.
    mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      next,
      makeSample({ charging: 1, soc: 60 }),
      80,
      3000,
    );
    mod.saveNotificationPrefs({ chargeComplete: false });
    const disabled = mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      makeSample({ charging: 1, soc: 79 }),
      makeSample({ charging: 0, soc: 80 }),
      80,
      4000,
    );
    expect(disabled.chargeComplete).toBe(false);
  });

  it('enforces low-battery hysteresis (20% trigger, 25% re-arm) and 6h cooldown', async () => {
    const mod = await import('../src/local/notifications');
    const t0 = 1_000_000;
    const hit = mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      makeSample({ soc: 21 }),
      makeSample({ soc: 19, rangeKm: 75 }),
      80,
      t0,
    );
    expect(hit.lowBattery).toBe(true);

    // Still below 25%: must NOT fire again.
    const stillLow = mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      makeSample({ soc: 19 }),
      makeSample({ soc: 18 }),
      80,
      t0 + 1000,
    );
    expect(stillLow.lowBattery).toBe(false);

    // Crosses 25% (re-arms), but still inside 6h cooldown -> blocked.
    mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      makeSample({ soc: 18 }),
      makeSample({ soc: 30 }),
      80,
      t0 + 2000,
    );
    const inCooldown = mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      makeSample({ soc: 22 }),
      makeSample({ soc: 19 }),
      80,
      t0 + 60_000,
    );
    expect(inCooldown.lowBattery).toBe(false);

    // After 6h cooldown -> fires again.
    const afterCooldown = mod.evaluateSampleNotification(
      'TESTVIN001',
      'MG4',
      makeSample({ soc: 22 }),
      makeSample({ soc: 18 }),
      80,
      t0 + mod.LOW_BATTERY_COOLDOWN_MS + 5000,
    );
    expect(afterCooldown.lowBattery).toBe(true);
  });
});
