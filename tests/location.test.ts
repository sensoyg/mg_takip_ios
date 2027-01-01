import { beforeEach, describe, expect, it, vi } from 'vitest';
import { buildSample, isValidGpsCoordinate } from '../src/core/metrics';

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

describe('vehicle location parsing and persistence', () => {
  beforeEach(() => {
    vi.resetModules();
    vi.stubGlobal('localStorage', makeLocalStorage());
    vi.stubGlobal('window', { Capacitor: undefined });
  });

  it('parses /konum and /location routes consistently', () => {
    for (const raw of [
      'capacitor://mgtakip.online/konum?vin=TEST123',
      'capacitor://mgtakip.online/location?vin=TEST123',
    ]) {
      const u = new URL(raw);
      expect(u.pathname === '/konum' || u.pathname === '/location').toBe(true);
      expect(u.searchParams.get('vin')).toBe('TEST123');
    }
  });

  it('validates GPS coordinates and rejects Null Island and out-of-range sentinels', () => {
    expect(isValidGpsCoordinate(41.043, 29.009)).toBe(true);
    expect(isValidGpsCoordinate(0, 0)).toBe(false);
    expect(isValidGpsCoordinate(0.00001, -0.00001)).toBe(false);
    expect(isValidGpsCoordinate(91, 29)).toBe(false);
    expect(isValidGpsCoordinate(41, 181)).toBe(false);
    expect(isValidGpsCoordinate(null, 29)).toBe(false);
    expect(isValidGpsCoordinate(Number.NaN, 29)).toBe(false);

    const valid = buildSample({
      vin: 'TESTVIN',
      ts: 1_700_000_000_000,
      source: 'live',
      status: {
        gpsPosition: {
          wayPoint: {
            position: { latitude: 41_043_123, longitude: 29_009_456 },
            speed: 0,
          },
        },
      },
      charging: null,
    });
    expect(valid.lat).toBeCloseTo(41.043123, 6);
    expect(valid.lon).toBeCloseTo(29.009456, 6);

    const nullIsland = buildSample({
      vin: 'TESTVIN',
      ts: 1_700_000_000_000,
      source: 'live',
      status: {
        gpsPosition: {
          wayPoint: {
            position: { latitude: 0, longitude: 0 },
          },
        },
      },
      charging: null,
    });
    expect(nullIsland.lat).toBeNull();
    expect(nullIsland.lon).toBeNull();

    const sentinel = buildSample({
      vin: 'TESTVIN',
      ts: 1_700_000_000_000,
      source: 'live',
      status: {
        gpsPosition: {
          wayPoint: {
            position: { latitude: 999_000_000, longitude: 29_009_456 },
          },
        },
      },
      charging: null,
    });
    expect(sentinel.lat).toBeNull();
    expect(sentinel.lon).toBeNull();
  });

  it('persists latest vehicle location even when saveLocations is false and isolates vehicles', async () => {
    const store = await import('../src/local/store');
    const repo = await import('../src/local/repo');

    store.saveSettings({ saveLocations: false });
    repo.saveVehicleLocation('REALVIN000000001', {
      lat: 40.9923,
      lon: 29.0275,
      ts: 1_700_000_001_000,
      heading: 180,
      speedKmh: 0,
      source: 'live',
    });

    const latest = repo.latestVehicleLocation('REALVIN000000001');
    expect(latest).not.toBeNull();
    expect(latest?.lat).toBeCloseTo(40.9923, 4);
    expect(latest?.lon).toBeCloseTo(29.0275, 4);
    expect(latest?.heading).toBe(180);

    expect(repo.latestVehicleLocation('UNRELATED')).toBeNull();
    expect(isValidGpsCoordinate(latest?.lat, latest?.lon)).toBe(true);
  });

  it('returns whichever valid location has the newest timestamp between saved location and mg4control sample', async () => {
    const store = await import('../src/local/store');
    const repo = await import('../src/local/repo');

    const vin = 'TESTVIN000000002';
    repo.saveVehicleLocation(vin, {
      lat: 40.99,
      lon: 29.02,
      ts: 1_700_000_001_000,
      heading: 90,
      speedKmh: 0,
      source: 'live',
    });

    store.insertLocalSample({
      vin,
      ts: 1_700_000_005_000,
      source: 'mg4control',
      statusTs: 1_700_000_005_000,
      soc: 80,
      rangeKm: 320,
      fuelPct: null,
      fuelRangeKm: null,
      odometerKm: 12000,
      auxV: 12.6,
      extTempC: 18,
      intTempC: 21,
      tyreFlBar: 2.5,
      tyreFrBar: 2.5,
      tyreRlBar: 2.5,
      tyreRrBar: 2.5,
      locked: 0,
      doorsOpen: 0,
      windowsOpen: 0,
      doorsOpenMask: 0,
      windowsOpenMask: 0,
      bonnetOpen: 0,
      bootOpen: 0,
      sunroofOpen: 0,
      handbrake: 0,
      engineOn: 1,
      powerMode: 2,
      speedKmh: 62,
      journeyId: 1,
      journeyDistanceKm: 1.2,
      climateOn: 1,
      seatHeatLeft: 0,
      seatHeatRight: 0,
      steeringHeat: 0,
      charging: 0,
      chargeCode: 0,
      gunConnected: 0,
      chargingPowerKw: 0,
      chargingVoltageV: null,
      chargingCurrentA: null,
      chargeAcVoltageV: null,
      chargeAcCurrentA: null,
      chargeRequestedCurrentA: null,
      chargeCurrentLimitA: null,
      batteryHeat: 0,
      chargeRemainingMin: null,
      targetSoc: 80,
      chargingDurationMin: null,
      mileageSinceChargeKm: null,
      energySinceChargeKwh: null,
      batteryCapacityKwh: 64,
      lat: 41.01,
      lon: 29.05,
      bytes: 0,
    });

    const newerFromSample = repo.latestVehicleLocation(vin);
    expect(newerFromSample?.ts).toBe(1_700_000_005_000);
    expect(newerFromSample?.lat).toBeCloseTo(41.01, 4);
    expect(newerFromSample?.speedKmh).toBe(62);

    repo.saveVehicleLocation(vin, {
      lat: 41.03,
      lon: 29.08,
      ts: 1_700_000_010_000,
      heading: 180,
      speedKmh: 75,
      source: 'server',
    });

    const newerFromSaved = repo.latestVehicleLocation(vin);
    expect(newerFromSaved?.ts).toBe(1_700_000_010_000);
    expect(newerFromSaved?.lat).toBeCloseTo(41.03, 4);
    expect(newerFromSaved?.heading).toBe(180);
  });
});
