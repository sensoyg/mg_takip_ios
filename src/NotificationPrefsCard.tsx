import { useState } from 'react';
import {
  getNotificationPrefs,
  saveNotificationPrefs,
  sendTestNotification,
  type NotificationPrefs,
} from './local/notifications';
import { syncBackgroundSession } from './local/widget';

const ITEMS: Array<{ key: keyof NotificationPrefs; label: string; desc: string }> = [
  {
    key: 'chargeComplete',
    label: 'Şarj tamamlandı / hedef sınıra ulaştı',
    desc: 'Şarj durduğunda veya hedef % değerine ulaşıldığında bildirir.',
  },
  {
    key: 'automationRan',
    label: 'Otomasyon çalıştı',
    desc: 'Planlanan yerel otomasyon görevleri çalıştırıldığında bildirir.',
  },
  {
    key: 'commandFailed',
    label: 'Komut başarısız oldu',
    desc: 'Araç komutu reddedildiğinde veya doğrulanamadığında bildirir.',
  },
  {
    key: 'lowBattery',
    label: 'Düşük batarya (<%20)',
    desc: '6 saat soğuma ve %25 tekrar kurulum eşiğiyle uyarır.',
  },
];

export function NotificationPrefsCard() {
  const [prefs, setPrefs] = useState<NotificationPrefs>(() => getNotificationPrefs());
  const [testing, setTesting] = useState(false);
  const [message, setMessage] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);

  const toggle = (key: keyof NotificationPrefs) => {
    const next = saveNotificationPrefs({ [key]: !prefs[key] });
    setPrefs(next);
    syncBackgroundSession();
  };

  const runTest = async () => {
    setTesting(true);
    setMessage(null);
    try {
      const result = await sendTestNotification();
      if (result.ok) {
        setMessage({ tone: 'success', text: 'Test bildirimi gönderildi.' });
      } else {
        setMessage({ tone: 'error', text: result.error ?? 'Test bildirimi gönderilemedi.' });
      }
    } finally {
      setTesting(false);
    }
  };

  return (
    <>
      <div className="section-title">Yerel bildirim tercihleri</div>
      <section className="card">
        <div className="form-stack">
          {ITEMS.map((item) => (
            <label
              key={item.key}
              className="row between"
              style={{ alignItems: 'flex-start', gap: 12, cursor: 'pointer' }}
            >
              <span style={{ flex: 1, minWidth: 0 }}>
                <span className="dim" style={{ display: 'block', fontWeight: 600, fontSize: 13.5 }}>
                  {item.label}
                </span>
                <span className="muted" style={{ display: 'block', fontSize: 12, lineHeight: 1.45 }}>
                  {item.desc}
                </span>
              </span>
              <input
                type="checkbox"
                checked={prefs[item.key]}
                onChange={() => toggle(item.key)}
                style={{ marginTop: 3 }}
              />
            </label>
          ))}
          {message ? (
            <div className={`alert ${message.tone === 'error' ? 'error' : 'success'}`}>
              {message.text}
            </div>
          ) : null}
          <div className="row" style={{ gap: 8, flexWrap: 'wrap' }}>
            <button
              type="button"
              className="btn secondary small"
              disabled={testing}
              onClick={() => void runTest()}
            >
              {testing ? 'Gönderiliyor…' : 'Test bildirimi gönder'}
            </button>
          </div>
        </div>
      </section>
    </>
  );
}
