import { SERVER_URL } from './api';
import type { BillingMember } from './local/admin-types';

function dateLabel(ts: number): string {
  return new Date(ts).toLocaleDateString('tr-TR', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
  });
}

function openExternalUrl(url: string): void {
  const plugin = window.Capacitor?.Plugins?.MgtExternal;
  if (plugin?.openUrl) {
    void plugin.openUrl({ url });
    return;
  }
  window.open(url, '_blank');
}

export function MembershipPanel({
  membership,
  frozen = false,
  statusTitle = 'Üyelik durumu',
}: {
  token?: string;
  userId?: string;
  membership: BillingMember | null;
  frozen?: boolean;
  statusTitle?: string | null;
}) {
  const hasVehicles = (membership?.vehicles.length ?? 0) > 0;

  return (
    <>
      <div className="alert">
        {frozen
          ? 'Hesabınız şu an donuk. Üyeliğinizi web panelinden yenileyip yönetici onayı sonrasında devam edebilirsiniz.'
          : !hasVehicles
            ? 'Bağlı gerçek araç yok. iSmart hesabınızı bağladığınızda araç bilgileriniz burada görünür.'
            : 'Sunucu bağlantılı üyeliğiniz etkin görünüyor. Üyelik ve yenileme işlemleri web paneli üzerinden yönetilir.'}
      </div>

      {statusTitle ? <div className="section-title">{statusTitle}</div> : null}
      <section className="card">
        {hasVehicles ? (
          membership!.vehicles.map((vehicle) => (
            <div className="kv" key={vehicle.vin}>
              <span>{vehicle.title}</span>
              <span>
                {vehicle.unlimited ? (
                  <span className="badge ok">SINIRSIZ</span>
                ) : vehicle.status === 'expired' ? (
                  <span className="badge danger">SÜRESİ DOLDU</span>
                ) : vehicle.status === 'active' ? (
                  <>
                    <span className="badge ok">ÖDENMİŞ</span>
                    {vehicle.effectiveUntil !== null ? (
                      <span className="muted" style={{ marginLeft: 6, fontWeight: 500 }}>
                        {dateLabel(vehicle.effectiveUntil)}
                      </span>
                    ) : null}
                  </>
                ) : (
                  <span className="badge warn">
                    DENEME
                    {vehicle.effectiveUntil !== null
                      ? ` · ${dateLabel(vehicle.effectiveUntil)}`
                      : ''}
                  </span>
                )}
              </span>
            </div>
          ))
        ) : (
          <div className="muted" style={{ fontSize: 12.5, lineHeight: 1.5 }}>
            Henüz bağlı gerçek araç yok.
          </div>
        )}
      </section>

      <div className="section-title">Web üzerinden üyelik yönetimi</div>
      <section className="card">
        <div className="form-stack">
          <div className="muted" style={{ fontSize: 12.5, lineHeight: 1.5 }}>
            iOS uygulamasında uygulama içi satın alma bulunmaz. Sunucu bağlantılı üyelik işlemleri
            Safari üzerinden <b>{SERVER_URL}</b> panelinden yapılır. Telefon-yerel mod sunucu
            üyeliği gerektirmez.
          </div>
          <button
            className="btn secondary"
            type="button"
            onClick={() => openExternalUrl(`${SERVER_URL}/uyelik`)}
          >
            Web’de üyeliği yönet
          </button>
        </div>
      </section>
    </>
  );
}
