import { useEffect, useState } from 'react';

interface BackgroundStatusValue {
  notificationsGranted?: boolean;
  notificationsPermission?: string;
  backgroundRefreshStatus?: 'available' | 'denied' | 'restricted' | string;
  lastBackgroundRefreshAt?: number | null;
  liveActivitiesEnabled?: boolean;
  serviceRunning?: boolean;
}

function refreshStatusLabel(status?: string): { text: string; tone: 'ok' | 'warn' | '' } {
  if (!status) return { text: 'OKUNUYOR', tone: '' };
  if (status === 'available') return { text: 'ETKİN', tone: 'ok' };
  if (status === 'restricted') return { text: 'KISITLI', tone: 'warn' };
  return { text: 'KAPALI', tone: 'warn' };
}

function formatStamp(ts?: number | null): string {
  if (!ts || !Number.isFinite(ts)) return 'Henüz yok';
  try {
    return new Date(ts).toLocaleString('tr-TR', {
      day: '2-digit',
      month: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
    });
  } catch {
    return 'Henüz yok';
  }
}

export function BackgroundStatus() {
  const plugin = window.Capacitor?.Plugins?.MgtBackground;
  const [status, setStatus] = useState<BackgroundStatusValue | null>(null);
  const [busy, setBusy] = useState<'notifications' | 'refresh' | null>(null);
  const [error, setError] = useState<string | null>(null);

  const refresh = async () => {
    if (!plugin?.status) return;
    try {
      const next = await plugin.status();
      if (next) setStatus(next);
    } catch {
      // Status is informational; keep the last known values.
    }
  };

  useEffect(() => {
    if (!plugin?.status) return;
    void refresh();
    const onVisible = () => {
      if (document.visibilityState === 'visible') void refresh();
    };
    document.addEventListener('visibilitychange', onVisible);
    window.addEventListener('focus', onVisible);
    const timer = window.setInterval(() => {
      if (document.visibilityState === 'visible') void refresh();
    }, 3000);
    return () => {
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisible);
      window.removeEventListener('focus', onVisible);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!plugin?.status) return null;

  const askNotifications = async () => {
    setBusy('notifications');
    setError(null);
    try {
      const next = await plugin.requestNotifications?.();
      if (next) setStatus(next);
      else await refresh();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Bildirim izni istenemedi.');
    } finally {
      setBusy(null);
    }
  };

  const openAppSettings = async () => {
    setError(null);
    try {
      if (plugin.openAppSettings) await plugin.openAppSettings();
      else await plugin.openNotificationSettings?.();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'iOS ayarları açılamadı.');
    }
  };

  const bgLabel = refreshStatusLabel(status?.backgroundRefreshStatus);

  return (
    <>
      <div className="section-title">Arka plan çalışması (iOS)</div>
      <section className="card">
        <div className="kv">
          <span>Bildirim izni</span>
          <span className={`badge ${status?.notificationsGranted ? 'ok' : 'warn'}`}>
            {!status ? 'OKUNUYOR' : status.notificationsGranted ? 'AÇIK' : 'KAPALI'}
          </span>
        </div>
        <div className="kv">
          <span>Arka Planda Uygulama Yenileme</span>
          <span className={`badge ${bgLabel.tone}`}>{bgLabel.text}</span>
        </div>
        <div className="kv">
          <span>Canlı Etkinlik (Dynamic Island)</span>
          <span className={`badge ${status?.liveActivitiesEnabled ? 'ok' : 'warn'}`}>
            {!status ? 'OKUNUYOR' : status.liveActivitiesEnabled ? 'AÇIK' : 'KAPALI'}
          </span>
        </div>
        <div className="kv">
          <span>Son arka plan yenileme</span>
          <span className="muted" style={{ fontSize: 12.5 }}>
            {formatStamp(status?.lastBackgroundRefreshAt)}
          </span>
        </div>
        <p
          className="muted"
          style={{ margin: '10px 0 0', fontSize: 12.5, lineHeight: 1.5 }}
        >
          iOS, yerel modda arka plan güncellemelerini <b>BGAppRefreshTask</b> ile pil ve kullanım
          alışkanlığına göre planlar (en az ~15 dk). Widget butonları, Denetim Merkezi ve Siri
          komutları uygulamayı açmadan doğrudan çalışır.
        </p>
        {error ? (
          <div className="alert error" style={{ marginTop: 10 }}>
            {error}
          </div>
        ) : null}
        <div className="row" style={{ marginTop: 12, gap: 8, flexWrap: 'wrap' }}>
          {!status?.notificationsGranted ? (
            <button
              type="button"
              className="btn secondary small"
              disabled={busy !== null}
              onClick={() => void askNotifications()}
            >
              {busy === 'notifications' ? 'İsteniyor…' : 'Bildirim iznini iste'}
            </button>
          ) : null}
          <button
            type="button"
            className="btn ghost small"
            disabled={busy !== null}
            onClick={() => void openAppSettings()}
          >
            iOS Ayarlarını Aç
          </button>
        </div>
      </section>
    </>
  );
}
