import { beforeEach, describe, expect, it, vi } from 'vitest';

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

describe('iOS widget snapshot and capacitor:// routing', () => {
  beforeEach(() => {
    vi.resetModules();
    vi.stubGlobal('localStorage', makeLocalStorage());
    vi.stubGlobal('window', { Capacitor: undefined });
  });

  it('parses capacitor://mgtakip.online routes consistently', () => {
    const urls = [
      'capacitor://mgtakip.online/',
      'capacitor://mgtakip.online/sarj?vin=TEST123',
      'capacitor://mgtakip.online/settings?tab=account',
    ];
    const parsed = urls.map((raw) => {
      const u = new URL(raw);
      return { path: u.pathname, vin: u.searchParams.get('vin'), tab: u.searchParams.get('tab') };
    });
    expect(parsed[0]).toEqual({ path: '/', vin: null, tab: null });
    expect(parsed[1]).toEqual({ path: '/sarj', vin: 'TEST123', tab: null });
    expect(parsed[2]).toEqual({ path: '/settings', vin: null, tab: 'account' });
  });

  it('builds complete widget snapshot with Live Activity metadata from recorded telemetry', async () => {
    const store = await import('../src/local/store');
    const widget = await import('../src/local/widget');
    const vin = 'TEST123';
    store.saveProfile({ email: 'test@example.invalid', mode: 'server' });
    store.saveVehicles([{ vin, active: 1, name: 'MG4' } as Parameters<typeof store.saveVehicles>[0][number]]);
    store.insertLocalSample({
      vin, ts: Date.now(), source: 'live', soc: 72, targetSoc: 80, locked: 1, charging: 0, climateOn: 0,
    } as Parameters<typeof store.insertLocalSample>[0]);
    const snap = widget.buildWidgetSnapshot();
    expect(snap.empty).toBe(false);
    expect(snap.vin).toBeTruthy();
    expect(snap.soc).not.toBeNull();
    expect(snap.targetSoc).toBeTypeOf('number');
    expect(snap.demo).toBe(false);
    expect(snap.lockCommand).toMatch(/^(lock|unlock)$/);
    expect(snap.climateCommand).toMatch(/^(climate_on|climate_off)$/);
    expect(snap.chargeCommand).toMatch(/^(charge_start|charge_stop)$/);
  });
});
