# MG Takip iOS Mimarisi

Bu belge MG Takip iOS uygulamasının mimarisini, yerel eklentilerini, arka plan motorunu ve
CI/CD derleme akışını açıklar.

## Genel yapı

- **Web katmanı:** React 19 + Vite + TypeScript (`src/`), mevcut Android/web arayüzüyle birebir
  aynı görsel bileşen ve CSS sınıflarını kullanır.
- **Hibrit köprü:** Capacitor **9.2** iOS (Swift Package Manager, `ios/App/CapApp-SPM`).
- **Ortak Swift çekirdeği (`ios/App/SharedCore/`):** Hem ana uygulama (`App`) hem de widget
  uzantısı (`MgtWidgetExtension`) tarafından doğrudan derlenir.
- **Kimlik ve hedef:** `com.mgtakip.app` + tek uzantı `com.mgtakip.app.widget` (toplam **2 App ID**),
  minimum **iOS 17.0** (Denetim Merkezi `ControlWidget` için `#available(iOS 18.0, *)`).

## Çift mod veri akışı

1. **Telefon-yerel mod:**
   - Arayüz `src/core/saic/` üzerinden doğrudan SAIC/iSmart API ile haberleşir (`CapacitorHttp`
     açık olduğu için CORS sorunu oluşmaz).
   - Veriler yerel SQLite veritabanında (`MgtLocalDb`), kimlik/token bilgileri iOS Keychain'de
     (`MgtSecureStore`) tutulur.
2. **Sunucu bağlantılı mod:**
   - `/api/mobile/sync` uç noktasından delta senkron yapılır ve yerel SQLite'a yazılır.
   - Sunucu adresi `mgtakip.online` varsayılanını veya `VITE_MGT_SERVER` CI girdisini kullanır.
3. **Demo modu:** Örnek MG4 verileriyle gerçek araca komut göndermeden çalışır.

## Native eklentiler (`ios/App/App/Plugins/`)

`MgtBridgeViewController` (`CAPBridgeViewController` alt sınıfı) 8 eklentiyi doğrudan kaydeder:

| JS adı | Swift sınıfı | Sorumluluk |
| --- | --- | --- |
| `MgtLocalDb` | `MgtLocalDbPlugin` | Yerel SQLite (`libsqlite3`), WAL modu, toplu işlem (`batch`) |
| `MgtSecureStore` | `MgtSecureStorePlugin` | iOS Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) |
| `MgtExternal` | `MgtExternalPlugin` | Dış `http`/`https` bağlantılarını sistem tarayıcısında açma |
| `MgtBackground` | `MgtBackgroundPlugin` | `BGAppRefreshTask` zamanlama, bildirim/Live Activity/yenileme durumu |
| `MgtWidget` | `MgtWidgetPlugin` | Snapshot, araç görseli, şifreli oturum senkronu, Live Activity, native güncelleme kuyruğu |
| `MgtVoice` | `MgtVoicePlugin` | `AVSpeechSynthesizer` (`tr-TR`) sesli yanıt |
| `MgtHaptics` | `MgtHapticsPlugin` | UIKit impact/notification/selection dokunsal geri bildirim |
| `MgtNotifications` | `MgtNotificationsPlugin` | `UNUserNotificationCenter` izin ve yerel bildirim planlama |

## SharedCore (`ios/App/SharedCore/`)

- **`MgtSharedStore.swift`:** `embedded.mobileprovision` dosyasından aktif App Group kimliğini
  otomatik çözer (AltStore/SideStore Team ID ekiyle uyumlu). Widget snapshot, özel araç görseli,
  gönderim durumu, native senkron kuyruğu, bildirim tekilleştirme bayrakları ve `CryptoKit.AES.GCM`
  ile şifreli `BackgroundSessionConfig` dosyasını yönetir.
- **`MgtSaicCrypto.swift`:** `src/core/saic/crypto.ts` dosyasının birebir Swift portu
  (`CryptoKit` + `CommonCrypto`). CI'da `tests/saic-crypto-vectors.json` vektörlerine karşı
  `ios/Scripts/verify_saic_crypto.swift` ile doğrulanır.
- **`MgtSaicClient.swift`:** `async/await` `URLSession` SAIC istemcisi (`event-id` sorgulama,
  otomatik tek seferlik yeniden giriş, `failureType != 0` reddetme, `metrics.ts` ile eşleşen
  telemetri çözümü).
- **`MgtServerClient.swift`:** Sunucu bağlantılı modda arka plan `/api/mobile/action` ve
  `/api/mobile/sync` çağrıları.
- **`MgtChargingAttributes.swift`:** ActivityKit `ActivityAttributes` modeli ve Live Activity
  başlatma/güncelleme/kapatma yöneticisi.
- **`MgtBackgroundCommandRunner.swift`:** Widget butonları, Live Activity **Durdur**, Denetim
  Merkezi, Siri/AppIntents ve `BGAppRefreshTask` için ortak komut/yenileme motoru. İzin
  kontrollerini (`allowWrite`, `allowSensitive`), iyimser snapshot güncellemesini, native kuyruğu
  ve yerel bildirimleri (şarj bitti + düşük batarya <%20 / %25 histerezis / 6s bekleme) yönetir.

## WidgetKit uzantısı ve AppIntents

- **`ios/App/MgtWidgetExtension/`:**
  - `MgtVehicleWidget.swift` (`systemSmall`, `systemMedium`, `systemLarge`,
    `accessoryCircular`, `accessoryRectangular`, `accessoryInline`)
  - `MgtChargingLiveActivity.swift` (Kilit ekranı kartı + Dynamic Island)
  - `MgtControlWidgets.swift` (`@available(iOS 18.0, *)` Kilitle, Klima, Şarj)
  - `MgtWidgetIntents.swift` (`MgtWidgetCommandIntent`, `MgtStopChargeLiveActivityIntent`)
  - `MgtWidgetBundle.swift`
- **`ios/App/App/AppIntents/MgtAppIntents.swift`:** Ana uygulamada çalışan Siri ve Kestirmeler
  intent'leri (`MgtAppShortcuts` Türkçe ifadeleriyle).

## CI/CD ve dağıtım

`.github/workflows/ios-build.yml` (`macos-latest`, Node 24):
1. `npm ci`, `npm run typecheck`, `npm test`, `npm run build:web`
2. `npx cap copy ios` → `ios/App/App/public/` ve `ios/App/App/capacitor.config.json`
3. `swiftc` + `verify_saic_crypto.swift` ile SAIC kripto eşitlik doğrulaması
4. `xcodegen generate --spec ios/App/project.yml`
5. `xcodebuild` ile imzasız Release `.app` derleme
6. `Payload/App.app` → `MG-Takip-iOS.ipa` paketleme ve zorunlu içerik doğrulaması (`App`,
   `public/index.html`, `capacitor.config.json`, `PlugIns/MgtWidgetExtension.appex/MgtWidgetExtension`)
7. `v*` etiketlerinde GitHub Release oluşturma ve `tools/update-altstore-source.mjs` ile
   `docs/source.json` güncelleme.
