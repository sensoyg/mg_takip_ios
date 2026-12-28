import type { Sample } from '../core/types';
import { metaGet, metaSet } from './store';

export interface NotificationPrefs {
  chargeComplete: boolean;
  automationRan: boolean;
  commandFailed: boolean;
  lowBattery: boolean;
}

export const DEFAULT_NOTIFICATION_PREFS: NotificationPrefs = {
  chargeComplete: true,
  automationRan: true,
  commandFailed: true,
  lowBattery: true,
};

export const LOW_BATTERY_THRESHOLD_PCT = 20;
export const LOW_BATTERY_REARM_PCT = 25;
export const LOW_BATTERY_COOLDOWN_MS = 6 * 60 * 60 * 1000;

const PREFS_KEY = 'ios.notifications';

function notificationsPlugin() {
  return window.Capacitor?.Plugins?.MgtNotifications;
}

export function getNotificationPrefs(): NotificationPrefs {
  const saved = metaGet<Partial<NotificationPrefs> | null>(PREFS_KEY, null);
  return {
    chargeComplete: saved?.chargeComplete ?? DEFAULT_NOTIFICATION_PREFS.chargeComplete,
    automationRan: saved?.automationRan ?? DEFAULT_NOTIFICATION_PREFS.automationRan,
    commandFailed: saved?.commandFailed ?? DEFAULT_NOTIFICATION_PREFS.commandFailed,
    lowBattery: saved?.lowBattery ?? DEFAULT_NOTIFICATION_PREFS.lowBattery,
  };
}

export function saveNotificationPrefs(patch: Partial<NotificationPrefs>): NotificationPrefs {
  const next: NotificationPrefs = { ...getNotificationPrefs(), ...patch };
  metaSet(PREFS_KEY, next);
  return next;
}

export async function dispatchLocalNotification(
  id: string,
  title: string,
  body: string,
  category = 'mgt-status',
): Promise<void> {
  const plugin = notificationsPlugin();
  if (!plugin?.scheduleLocal) return;
  try {
    await plugin.scheduleLocal({ id, title, body, category });
  } catch {
    // Notifications are best-effort and require user permission on iOS.
  }
}

export function evaluateSampleNotification(
  vin: string,
  title: string,
  prevSample: Sample | null,
  nextSample: Sample,
  targetSoc: number | null,
  now = Date.now(),
): { chargeComplete: boolean; lowBattery: boolean; alerts: Array<{ id: string; title: string; body: string }> } {
  const prefs = getNotificationPrefs();
  const alerts: Array<{ id: string; title: string; body: string }> = [];
  let chargeComplete = false;
  let lowBattery = false;

  const cycleKey = `ios.notif.chargeDone.${vin}`;
  const stoppedCharging = prevSample?.charging === 1 && nextSample.charging === 0;
  const crossedTarget =
    prevSample?.soc !== null &&
    prevSample?.soc !== undefined &&
    nextSample.soc !== null &&
    targetSoc !== null &&
    prevSample.soc < targetSoc &&
    nextSample.soc >= targetSoc;

  if (nextSample.charging === 1 && targetSoc !== null && nextSample.soc !== null && nextSample.soc < targetSoc) {
    metaSet(cycleKey, false);
  }

  const alreadySentForCycle = Boolean(metaGet<boolean>(cycleKey, false));
  if (prefs.chargeComplete && !alreadySentForCycle && (stoppedCharging || crossedTarget)) {
    chargeComplete = true;
    metaSet(cycleKey, true);
    const socPart = nextSample.soc !== null ? `%${Math.round(nextSample.soc)}` : 'Tamamlandı';
    const rangePart =
      nextSample.rangeKm !== null && Number.isFinite(nextSample.rangeKm)
        ? ` · ${Math.round(nextSample.rangeKm)} km`
        : '';
    alerts.push({
      id: `charge-complete-${vin}`,
      title: `${title} şarjı tamamlandı`,
      body: `Batarya ${socPart}${rangePart}`,
    });
  }

  const lowArmKey = `ios.notif.lowArmed.${vin}`;
  const lowLastKey = `ios.notif.lowLastAt.${vin}`;
  const armed = metaGet<boolean>(lowArmKey, true);
  const lastAt = metaGet<number>(lowLastKey, 0);

  if (nextSample.soc !== null && nextSample.soc >= LOW_BATTERY_REARM_PCT) {
    metaSet(lowArmKey, true);
  } else if (
    prefs.lowBattery &&
    nextSample.soc !== null &&
    nextSample.soc < LOW_BATTERY_THRESHOLD_PCT &&
    armed &&
    (lastAt <= 0 || now - lastAt >= LOW_BATTERY_COOLDOWN_MS)
  ) {
    lowBattery = true;
    metaSet(lowArmKey, false);
    metaSet(lowLastKey, now);
    const rangePart =
      nextSample.rangeKm !== null && Number.isFinite(nextSample.rangeKm)
        ? ` (${Math.round(nextSample.rangeKm)} km)`
        : '';
    alerts.push({
      id: `low-battery-${vin}`,
      title: `Düşük batarya: ${title}`,
      body: `Batarya seviyesi %${Math.round(nextSample.soc)}${rangePart}. Şarj planlamanızı öneririz.`,
    });
  }

  return { chargeComplete, lowBattery, alerts };
}

export function notifySampleTransition(
  vin: string,
  title: string,
  prevSample: Sample | null,
  nextSample: Sample,
  targetSoc: number | null,
): void {
  const { alerts } = evaluateSampleNotification(vin, title, prevSample, nextSample, targetSoc);
  for (const alert of alerts) {
    void dispatchLocalNotification(alert.id, alert.title, alert.body, 'mgt-battery');
  }
}

export function notifyAutomationRan(name: string, summary: string): void {
  if (!getNotificationPrefs().automationRan) return;
  void dispatchLocalNotification(
    `automation-${Date.now()}`,
    `Otomasyon çalıştı: ${name}`,
    summary,
    'mgt-automation',
  );
}

export function notifyCommandFailed(commandLabel: string, detail?: string | null): void {
  if (!getNotificationPrefs().commandFailed) return;
  void dispatchLocalNotification(
    `cmd-fail-${Date.now()}`,
    `Komut başarısız: ${commandLabel}`,
    detail?.trim() || 'Araç komutu doğrulanamadı. Lütfen tekrar deneyin.',
    'mgt-command',
  );
}

export async function sendTestNotification(): Promise<{ ok: boolean; error?: string }> {
  const plugin = notificationsPlugin();
  if (!plugin?.scheduleLocal) {
    return { ok: false, error: 'Bildirim eklentisi yalnızca iOS uygulamasında kullanılabilir.' };
  }
  try {
    const status = await plugin.status?.();
    if (!status?.granted) {
      const requested = await plugin.requestPermission?.();
      if (!requested?.granted) {
        return { ok: false, error: 'Bildirim izni verilmedi. iOS Ayarlar’dan açabilirsiniz.' };
      }
    }
    await plugin.scheduleLocal({
      id: 'mgt-test-notification',
      title: 'MG Takip',
      body: 'Yerel bildirimler çalışıyor. Şarj, otomasyon ve komut uyarıları buradan gelecek.',
      category: 'mgt-test',
    });
    return { ok: true };
  } catch (error) {
    return {
      ok: false,
      error: error instanceof Error ? error.message : 'Test bildirimi gönderilemedi.',
    };
  }
}
