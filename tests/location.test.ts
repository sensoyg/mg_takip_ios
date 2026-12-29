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

  it('persists latest vehicle location even when saveLocations is false and reads demo coordinates', async () => {
    const store = await import('../src/local/store');
    const repo = await import('../src/local/repo');
    const demo = await import('../src/local/demo');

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

    await demo.startLocalDemo();
    const demoLoc = repo.latestVehicleLocation('DEMOMG4000000001');
    expect(demoLoc).not.toBeNull();
    expect(isValidGpsCoordinate(demoLoc?.lat, demoLoc?.lon)).toBe(true);
  });
});
