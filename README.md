# MG Takip iOS

**MG Takip iOS**, MG iSmart hesabınızdaki aracınızın batarya, şarj, sürüş, klima ve durum
verilerini gösteren bağımsız bir **iOS** uygulamasıdır. **Capacitor 9.2 (SPM)** üzerine kurulu
React 19 + TypeScript arayüzünü, saf Swift native eklentileri ve tek bir **WidgetKit** uzantısıyla
birleştirir. Sunucu bağlantılı modun yanında **sunucu olmadan yalnızca iSmart hesabınızla** da
çalışabilir.

> **Bağımsız proje:** MG Takip, MG veya SAIC ile bağlantılı, onlar tarafından yetkilendirilmiş
> ya da resmi bir uygulama değildir. MG ve iSmart, ilgili hak sahiplerinin tescilli
> markalarıdır. Uygulama yalnızca kullanıcının kendi iSmart hesabı ve aracı için veri gösterir.

Proje **MIT lisanslıdır**.

## Özellikler

- **Çift kullanım modu + Demo**
  - **Telefon-yerel mod:** MG Takip sunucusuna gerek duymadan doğrudan iSmart hesabınızla çalışır.
    Veriler, ayarlar, otomasyonlar, komut geçmişi ve grafikler cihazdaki SQLite veritabanında
    saklanır; iSmart şifresi ve token'lar **iOS Keychain** içinde tutulur.
  - **Sunucu bağlantılı mod:** Varsayılan olarak `mgtakip.online` (veya CI'da `VITE_MGT_SERVER`
    ile verdiğiniz özel sunucu adresi) üzerinden `/api/mobile/sync` ile delta senkron yapar.
  - **Demo modu:** Hesap açmadan örnek MG4 verileriyle arayüzü ve widget'ları deneyebilirsiniz.
- **Araç ekranları:** Mevcut Android/web tasarımına sadık Panel, Kontrol, Klima, Şarj, Sürüş,
  Grafikler, Planlama, Otomasyonlar, Ayarlar, Gizlilik ve Hesap Silme ekranları.
- **Tek WidgetKit uzantısı (`com.mgtakip.app.widget`):** Toplam yalnızca **2 App ID** kullanır
  (ücretsiz Apple ID + SideStore/AltStore 3 App ID limitiyle tam uyumlu).
  - Ana Ekran widget'ları (`systemSmall`, `systemMedium`, `systemLarge`) — hızlı **Kilit**, **Klima** ve **Şarj** butonları.
  - Kilit Ekranı widget'ları (`accessoryCircular`, `accessoryRectangular`, `accessoryInline`).
  - **Şarj Canlı Etkinliği (ActivityKit + Dynamic Island)** — anlık yüzde, güç, kalan süre ve **Durdur** butonu.
  - **iOS 18+ Denetim Merkezi (`ControlWidget`)** — Kilitle, Klima ve Şarj kısayolları.
- **Siri ve Kestirmeler (`AppIntents`):** Pil durumu, aracı kilitle/aç (onaylı), klima, ön cam çöz,
  şarj başlat, korna+far (onaylı) ve hızlı eylem.
- **Arka plan yürütme:** Widget/Denetim Merkezi/Siri komutları ve `BGAppRefreshTask` periyodik
  yenilemesi doğrudan Swift (`MgtBackgroundCommandRunner`) ile çalışır; oturum bilgisi App Group
  içinde `CryptoKit.AES.GCM` ile şifreli saklanır.
- **Yerel bildirimler:** Şarj tamamlandı, otomasyon çalıştı, komut başarısız ve düşük batarya
  (<%20, %25 histerezis + 6 saat bekleme) için 4 bağımsız anahtar.
- **Dokunsal geri bildirim:** `UIImpactFeedbackGenerator` / `UINotificationFeedbackGenerator` tabanlı
  haptic desteği.
- **Güvenlik ve gizlilik:** Reklam, analitik veya izleme SDK'sı yoktur. Google Play Billing ve
  Play Integrity tamamen kaldırılmıştır. Release JS paketi otomatik obfuscate edilir.

## Kurulum (SideInstaller / SideStore / AltStore)

Gereksinimler: **iOS 17.0 veya üzeri** (Denetim Merkezi kontrolleri için **iOS 18.0+**).

### Seçenek 1: SideInstaller Kaynağı (Bilgisayarsız Güncelleme — Önerilen)

**SideInstaller v2.7.3+** (veya uyumlu olduğunda SideStore/AltStore) içinde **Tools → Sources**
bölümüne aşağıdaki adresi ekleyin:

```
https://raw.githubusercontent.com/sensoyg/mg_takip_ios/main/docs/source.json
```

`main` dalına yapılan her güncelleme ve her `v*` etiketi sonrasında GitHub Actions yeni IPA
paketini yayınlar ve `docs/source.json` dosyasını otomatik olarak `buildVersion` ve `sha256`
bilgileriyle günceller. Böylece telefonunuzdan tek dokunuşla güncelleme alabilirsiniz.

### Seçenek 2: GitHub Actions IPA İndirme

1. Bu deponun **Actions** sekmesindeki son başarılı **Build MG Takip iOS IPA** çalışmasını açın.
2. **Artifacts** altından `MG-Takip-iOS` arşivini indirip `MG-Takip-iOS.ipa` dosyasını çıkarın.
3. SideInstaller, `iloader`, SideStore veya AltStore ile telefonunuza yükleyin (`com.mgtakip.app` + `com.mgtakip.app.widget`).

> **App Group notu:** Ücretsiz imzalama sırasında App Group kimliğinin sonuna Team ID eklenebilir.
> `MgtSharedStore` aktif App Group'u çalışma anında `embedded.mobileprovision` içinden otomatik
> okuyarak uygulama ile widget arasındaki paylaşımı korur.

## Özel Sunucu ile Derleme

Kendi MG Takip sunucunuzu kullanmak için GitHub Actions → **Build MG Takip iOS IPA** →
**Run workflow** üzerinden `server_url` alanına sunucu adresinizi (örn. `https://mg.alanadiniz.com`)
girin. İsterseniz hızlı test için `skip_obfuscate` seçeneğini işaretleyebilirsiniz.

## Geliştirme ve Doğrulama

```bash
npm ci
npm run typecheck
npm test
npm run build:web
npx cap copy ios
```

iOS Xcode projesi kaynakta tutulmaz; `ios/App/project.yml` üzerinden XcodeGen ile üretilir:

```bash
xcodegen generate --spec ios/App/project.yml
```

## Lisans

MIT
