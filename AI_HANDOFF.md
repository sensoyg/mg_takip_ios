# MG Takip — Yapay Zeka Devir Teslim ve Proje El Kitabı (`AI_HANDOFF.md`)

> **Son Güncelleme:** 2027-01-02 · iSmart, konum ve 3D · iOS v1.3.2 ve MG4Control v2.7.3.3 (32). Yayımlanmış iOS derlemesi için docs/source.json kontrol edilir.
> **Durum:** Tek doğruluk kaynağı (Single Source of Truth). Eski [ARCHITECTURE.md](ARCHITECTURE.md) hibrit/Capacitor döneminden kalmadır; güncel mimari ve operasyon detayları için **bu dosyayı** esas alın.

---

### 2027-01-02 · iOS 1.3.2 (build 30) · iSmart, konum ve 3D

- `fccd83b` için [GitHub Actions](https://github.com/sensoyg/mg_takip_ios/actions/runs/53316672910) IPA derleme ve yüklemeyi tamamladı. Son git bağlantısı zaman aşımına uğradığından iş başarısız görünüyor. Yüklenmiş [MG-Takip-iOS-1.3.2-b30.ipa](https://github.com/sensoyg/mg_takip_ios/releases/download/latest/MG-Takip-iOS-1.3.2-b30.ipa) yeniden indirildi. 8.965.294 bayt, GitHub SHA-256, ZIP bütünlüğü, uygulama ve widget 1.3.2 / 30 ve gömülü sahne doğrulandı. SideStore kaydı aynı paketle tools/update-altstore-source.mjs kullanılarak tamamlandı.
- Ek yerel entegrasyon testinde MG4Control bağlantısı açıkken 136 dakikalık sensör ve 3 dakikalık kilometre kaydı kullanıldı. Sahte iSmart yanıtlarıyla zorunlu durum ve şarj sorguları, mobile/sync üzerinden yeni konum, cam, el freni, akü, SoC ve durum saati doğrulandı.

- Ana ekran, Kontrol ve Şarj ekranında aşağı çekme ile Konum yenilemesi seçili araç için aynı sorguyu çalıştırır. Sunucuda mevcut mobile/action refresh çağrısı iSmart durum ve şarj verilerini ister, ardından telefon senkronize olur. Yerel modda fetchStatusAndCharging tüm desteklenen ölçümleri kaydeder. Sunucu kurulumu değişmedi.
- Konum açıldığında GPS yoksa veya beş dakikadan eskiyse, veri toplama duraklatılmadığı sürece o ekran için bir kez sorgulanır. Periyodik sorgu sıklığı değişmedi. GPS alan zamanı ve iSmart durum zamanı dikkate alınır. Önbellekteki tarihsiz GPS yeni kabul edilmez. Kontrol ekranında 15 dakikadan eski ölçümler “Son bilinen” olarak işaretlenir. iSmart eksik veri döndürebilir.
- Haritalar uydu ve yol etiketleriyle açılır. Şarj ekranındaki 3D görünüm SoC varsa batarya kesitiyle başlar. Araç düğmesi dış görünüme geçer. Özel fotoğraf tercihi korunur.
- Model alanında sürükleme dış sayfa kaydırmasına önceliklidir. Klima sabit kalır. Sabit geometriler malzemeye göre birleştirilir. Piksel oranı ve poligon sayısı değişmedi. Aynı HD WebGL testinde Kontrol ve Klima için çizim çağrıları 190'dan 78'e indi. Bu ölçüm cihaz FPS testi değildir.
- TypeScript, 20 web testi, 94 sunucu testi, 4 RGBA görsel ve iki modelin paketlenmiş sahne geçişleri kontrol edildi. Fiziksel iPhone ve gerçek iSmart hesabı ile ayrıca doğrulanmalı.
- Kullanıcı bu proje için test edilen değişikliklerin doğrudan main üzerinden SideStore OTA olarak yayımlanmasını istedi.

### 2027-01-02 · MG4 ekran geçişleri · iOS 1.3.1 (build 29)

- [GitHub Actions](https://github.com/sensoyg/mg_takip_ios/actions/runs/53314187965) başarıyla tamamlandı. `main` sürüm commit’i `520c595`, SideStore kaynak güncellemesi `0eb664f`. [MG-Takip-iOS-1.3.1-b29.ipa](https://github.com/sensoyg/mg_takip_ios/releases/download/latest/MG-Takip-iOS-1.3.1-b29.ipa) indirildi. Dosya boyutu (8.950.956 bayt) ve SHA-256 değeri kaynakla eşleşti. ZIP bütünlüğü, uygulama ve widget sürümleri (1.3.1 / 29) ve gömülü 3D sahnenin test paketiyle birebir eşleşmesi doğrulandı.
- 19 web testi, 94 sunucu testi, TypeScript, web derlemesi ve 4 RGBA görsel kontrolü geçti. Fiziksel iPhone testi yapılmadı.

- 1.3.0’da her hedef yeni WKWebView açıyor ve ilk kareye kadar eski görseli gösteriyordu. MgtRootView artık pencere başına tek VehicleRenderer saklar. Aynı model için dosya okuma, SHA-256 ve geometri çözümü ilk yüklemede gerçekleşir. HD seçimi değişince sahne yeniden kurulur.
- Geçişte önceki ekran son 3D kareyi korur. Aktif ekran aynı sahneyi devralır. Eski ekranın kapanması yeni ekranı durduramaz. Sahne görünmezken çizim durur. 3D kapatılınca veya oturum sonlandığında kaynaklar bırakılır. 3D açıkken statik görsel yalnızca hata durumunda kullanılır.
- Kamera ilk çizilebilir karede hareket eder, en kısa açıdan döner ve dikey kadraja uyum sağlar. Klima görünümü tepede kilitlidir. Zemin kenarları siyaha yumuşak geçer. Aynı model dosyası kullanılabilir. Sunucu, araç uygulaması ve model dosyası güncellemesi gerekmez.
- Geçiş düzeltmesi `ef53f7f` [test derlemesinden](https://github.com/sensoyg/mg_takip_ios/actions/runs/53289688174) geçti. Standart ve HD modellerde sahne duraklatma ve devam etme, dört farklı görünümden klimaya geçiş ve ekran kenarlarının siyaha ulaşması kontrol edildi.
- Cihaz doğrulaması için ana ekran, klima, kontrol ve şarj arasında hızlı gidip dönün. Geri kaydırmayı yarıda iptal edin. Modeli değiştirip uygulamayı arka plana alın. Eski stok görsele sıçrama, kapalı kalan model veya klima düğmelerinde kayma olmamalı.

### 2027-01-02 · MG4 Studio · iOS 1.3.0 (build 27)

- [GitHub Actions](https://github.com/sensoyg/mg_takip_ios/actions/runs/53286154218) ikinci denemede tamamlandı. İlk denemede GitHub paket yükleme servisi zaman aşımına uğradı. SideStore kaynağı `docs/source.json` güncellendi. Yayımlanan `MG-Takip-iOS-1.3.0-b27.ipa` yeniden indirildi. Boyut (8.937.301 bayt), SHA-256, ZIP bütünlüğü, uygulama ve widget sürümleri ve gömülü 3D sahne doğrulandı.

- MG4 ve demoda Ayarlar → 3D araç görünümü. Kullanıcının özel MG4-Luxury-HD.mg4 veya MG4-Luxury.mg4 dosyası boyut ve SHA-256 kontrolüyle yerel olarak alınır. Yeniden dağıtım izni doğrulanmadığı için model kaynak ağacına ve IPA’ya eklenmez. Özel fotoğraf ana sayfa ve şarjda önceliklidir. Widget değişmedi.
- MgtVehicle3D.swift yalnızca görsel durum verisini yerel WKWebView’a aktarır. npm run build:web, tools/vehicle3d içindeki Three.js sahnesini www/vehicle/index.html olarak paketler. Yeni sorgu, komut veya uzak kaynak yok. Hareketsiz sahne sürekli çizilmez. Erişilebilirlikte Hareketi Azalt desteklenir.
- Sürükle, iki parmakla yakınlaştır, çift dokunarak sıfırla. Klima ve ısıtma efektleri ölçülen durumla çalışır. SoC katmanı şarj ekranındaki pil düğmesinde. Hücre geometrisi ve hava akımı temsilidir. AC 1–3, DC 10–12, bilinmeyen tipte istasyon çizilmez. Fiş takılıysa kapak açık, enerji akışı yalnızca aktif şarjda.
- Batarya katmanında yüzde etiketi ve aktif şarjda soketten pakete temsili akış bulunur. tests/vehicle3d.test.js ile geometri, şarj ve doluluk durumları sınanır. Yerel doğrulama 19 web, 94 sunucu testi ve altı WebGL görünümünü kapsar.
- Xcode 26 WebKit çağrısında WKWebView.callAsyncJavaScript için çerçeve ve içerik dünyası etiketleri sırasıyla `in: nil, in: .page` olmalı.
- Studio’daki yeni kapalı DC ünite, ayrı AC istasyonu, detaylı kabin ve yumuşak hava akışı iOS’a aktarıldı. Klima açılışı 710 ms sürer, sonra kamera tam tepede sabit kalır. Hareketi Azalt seçiliyken geçiş anlıktır. Başka sayfadan geçiş ve dokunma kilidi ayrı yönetilir.
- HD model 375.487 üçgen ve 3.517.912 bayt. Eski 221.784 üçgenli model de geçerlidir. Ekran yoğunluğu en fazla 3×, ilk renk siyah. Ana görünümde fiş takılı değilken zemin yansıması kamera veya kaplama değişiminde yeniden çizilir. Daha düşük cihaz yükü için eski dosya içe aktarılabilir.
- Dağıtım `main` üzerinden GitHub Actions ve SideStore kaynağıyla yapılır. Sunucu, MG4Control ve DiPlay güncellemesi gerekmez. Fiziksel cihazda bellek, kaydırma, kamera ve gerçek şarj verileri ayrıca doğrulanmalı.

## 1. Yapay Zeka Devir Teslim ve Güncelleme Protokolü (Zorunlu Kurallar)

Bu projede çalışan **her** yapay zeka (Antigravity/Gemini, Claude, ChatGPT/Codex, Cursor, Copilot vb.) şu kurallara uymak zorundadır:

1. **İlk Okuma:** Yeni oturum başında veya kullanıcı "notu oku", "buradan devam et" dediğinde kod yazmadan önce şu sırayla okuyun:
   - `AI_HANDOFF.md` (bu dosya)
   - `GEMINI.md` (koruma ve tasarım kuralları)
   - Sunucu deployment veya `MG4Control_modified` release/imzalama işi varsa: `.agents/skills/mg4-release-ops/SKILL.md`
2. **Yaşayan Belge (Living Document):** Her anlamlı ilerleyişte (sürüm/build artışı, commit, veritabanı şema değişikliği, yeni/değişen API uç noktası, iOS/WidgetKit/MG4Control davranış değişikliği, öğrenilen yeni hata/tuzak veya sürüm günlüğü) **`AI_HANDOFF.md` dosyasını aynı işlemde güncelleyin**.
3. **Herkese Açık Repo Gizlilik Kuralı:** Hem `sensoyg/mg_takip_ios` hem de `sensoyg/MG4Control_modified` GitHub'da **public** (herkese açık) depolardır. Hiçbir dosyaya **gerçek VIN, kişisel e-posta, gerçek sunucu Public IP'si, gerçek `sslip.io`/domain, parola, cihaz anahtarı (tam değer), keystore, token veya kişisel konum** yazmayın. Yalnızca `<SUNUCU_IP>`, `<YOUR-DOMAIN>`, `<VIN>`, `<ADMIN_EMAIL>` gibi yer tutucular kullanın.
4. **Sunucu Komutu Kuralı:** Kullanıcıya Oracle Cloud sunucusu için herhangi bir güncelleme/kontrol komutu verirken **her zaman** Windows PowerShell SSH bağlantı komutunu da birlikte verin:
   ```powershell
   ssh -o ServerAliveInterval=30 -i "$env:USERPROFILE\Downloads\mg.key" opc@<SUNUCU_IP>
   ```
5. **Salt Doküman Commit Kuralı:** Yalnızca doküman/kural dosyaları (`AI_HANDOFF.md`, `GEMINI.md`, `AGENTS.md`, `CLAUDE.md`, `*.md`) değiştiğinde commit mesajına **`[skip ci]`** ekleyin; aksi hâlde `.github/workflows/ios-build.yml` gereksiz bir 7 dakikalık macOS derlemesi başlatıp iOS build numarasını artırır.
6. **İletişim ve Onay:** Kullanıcıya Türkçe, kısa ve net yanıt verin. Beklenmedik mimari değişiklikler, yıkıcı işlemler veya dışarıya etkili adımlar öncesinde onay alın.

---

## 2. Proje Ekosistemi ve Güncel Sürüm Tablosu

| Bileşen | Depo / Dizin | Güncel Sürüm | Referans Commit | Teknoloji | Dağıtım |
| --- | --- | --- | --- | --- | --- |
| **Öz-Sunucu (Self-Hosted)** | `sensoyg/mg_takip_ios` → `server/` | **`v1.2.3`** | `58189b3` | FastAPI + WebSocket (`live_hub`) + SQLite (WAL) + Caddy 2 + Docker Compose | Oracle Cloud Always Free `VM.Standard.E2.1.Micro` (Oracle Linux 9, `eu-amsterdam-1`, 1 GB RAM + 2 GB `/swapfile`) |
| **iOS Uygulaması & WidgetKit** | `sensoyg/mg_takip_ios` → `ios/` | **v1.3.2 (build 30)** | `fccd83b` (SideStore kaydı bu sürüm belgesiyle birlikte) | Native SwiftUI + iOS 26 Liquid Glass + `URLSessionWebSocketTask` + WidgetKit / ActivityKit / ControlWidget / AppIntents + yedek Capacitor 9.2 web sheet | GitHub Actions (`macos-26-intel`) → GitHub Release `latest` → SideStore/AltStore (`docs/source.json`) |
| **Araç İçi Android (AAOS 9)** | `sensoyg/MG4Control_modified` | **v2.7.3.3 (`versionCode = 32`)** | `8c2bf69f` (tag `v2.7.3.3`) | Kotlin/Android (`minSdk 28`, `targetSdk 34`, `online` + `offline` flavor, `okhttp:4.12.0` yalnız `online`) — `SliDeeN/MG4Control` fork'u | GitHub Actions (`release.yml`, AOSP platform imzası v1+v2+v3) → fork-only OTA |

- **SideStore / AltStore Kaynak URL'i:** `https://raw.githubusercontent.com/sensoyg/mg_takip_ios/main/docs/source.json`
- **iOS Paket Kimlikleri:** `com.mgtakip.app` + `com.mgtakip.app.widget` (ücretsiz Apple ID'deki 3 App ID sınırına sığması için **toplam 2 App ID**)
- **iOS Sürüm Dosyaları:** `package.json` (`"version": "1.3.2"`), `ios/App/project.yml` (`MARKETING_VERSION: "1.3.2"`). CI build numarasını otomatik artırır.
- **MG4Control Sürüm Dosyası:** `MG4Control_modified/app/build.gradle.kts` (`versionCode = 32`, `versionName = "2.7.3.3"`).

---

## 3. Hedef Araç, Donanım Profili ve Kullanıcı Tercihleri

- **Hedef Araç:** 2023 **MG4 Luxury** (`EH32` serisi, `TR` bölgesi)
- **Doğrulanmış Donanım Özellikleri:**
  - Sunroof: **YOK** (sunucuda `vehicleModelConfiguration` üzerinden otomatik algılanır; `hasSunroof == false` iken sensör ve grafikler gizlenir)
  - Arka koltuk ısıtma: **YOK** (arayüzden çıkarıldı)
  - Uzaktan cam açma/kapama: **DESTEKLENMİYOR** (EH32 kısıtı; kontrol butonları gizli, yalnızca sensör okuma satırı açık)
  - Elektronik el freni (EPB): **VAR** (`resolvedHandbrakeEngaged(for:)` ile park/kilit/şarj/kontak kapalı+durağan durumda `"Çekili"`, hareket hâlindeyken `"Bırakılı"`)
  - Ön koltuk ısıtma ve direksiyon ısıtma: **VAR** (`mg4_climate` araç görseli üzerinde doğrudan donanım konumuna hizalı)
- **Çalışma Modu:** Self-hosted sunucu + araç içi `MG4Control_modified` 1 Hz bulut eşitlemesi. iOS uygulaması bağımsız ikinci bir program gibi değil, **sunucunun uzantısı** olarak çalışır (sunucu tek doğruluk kaynağıdır).
- **Kullanıcı Tercihleri:**
  - Günlük maliyete şarj maliyeti katılmaz; şarj maliyeti üstteki `"X şarj"` hücresinde, sürüş maliyeti alttaki `"Günlük sürüş maliyeti"` alanında gösterilir.
  - Araç `READY` durumuna geçtikten sonra `READY`'den çıkana kadar sürüş bölünmemelidir.
  - Batarya/Raporlar ekranında gereksiz Lastikler kartı istenmez; lastik basınçlarının yanında sıcaklık (`°C`) Kontrol ekranında gösterilir.
  - Harita üzerindeki araç yön oku Tesla tarzında aracın baktığı yönü (`heading`) göstermelidir.
  - 4×2 (orta) widget'ta araç silueti küçük kalmamalı, çerçeveyi dengeli doldurmalıdır.
  - Yerel moddan sunucu moduna geçerken önceki yerel önbellek temizlenir.
  - Dijital anahtar (BLE) hakkında soru soruldu ancak **henüz uygulanmadı** (protokol/donanım fizibilitesi gerektirir).

---

## 4. Tasarım Sistemi, iOS 26 Liquid Glass ve Asset Standartları

Tüm kurallar `GEMINI.md` ve `ios/App/SharedCore/CarTheme.swift` ile zorunlu kılınır:

- **Estetik:** Tesla / Rivian tarzı minimalist OLED.
  - Ana zemin: saf siyah `#000000` (`CarTheme.background`)
  - İkincil yüzey: mat koyu antrasit `#161618` (`CarTheme.surface`), en fazla `1px` yarı saydam beyaz kenarlık (~%8 opaklık)
  - Neon renk, renkli arka plan gradyanı ve glow **yasaktır**.
- **Anlamsal Renkler (yalnızca aktif donanım durumu veya grafik serisi):**
  - `charging`: `#30D158` (yeşil)
  - `heating`: `#FF6B2C` (sıcak turuncu)
  - `cooling`: `#5AC8FA` (buz mavisi)
  - `warning`: `#FF453A` (kırmızı)
- **Tipografi:** Yalnızca SF Pro. Değişen tüm sayılarda (`%`, `km`, `kW`, `°C`, `bar/psi/kPa`, `TL`, süre) `.monospacedDigit()` kullanılır.
- **iOS 26 Liquid Glass:**
  - `#available(iOS 26, *)` altında **gerçek** `.glassEffect` + `GlassEffectContainer` kullanılır.
  - `#if compiler`, `UIDesignRequiresCompatibility` veya buzlu cam (blur) ikamesi **yasaktır**.
  - Yalnızca iOS 17–18 için temiz `CarTheme.surface` fallback bırakılır.
  - CI mutlaka `Xcode 26.x` / `iOS 26 SDK` sağlayan `macos-26-intel` runner'ında çalıştırılır (`macos-26` arm64 kuyruk zaman aşımından kaçınmak için).
- **Şeffaf Araç Görselleri (`Assets.xcassets`):**
  - Ana uygulama: `ios/App/App/Assets.xcassets/{mg4_hero,mg4_control,mg4_climate}.imageset/`
  - Widget uzantısı: `ios/App/MgtWidgetExtension/Assets.xcassets/mg4_hero.imageset/`
  - **Kural:** Tüm `mg4_*.png` dosyaları **32-bit `RGBA`** ve 4 köşesi tam şeffaf (`alpha == 0`) olmalıdır; opak siyah `RGB` PNG eklenemez (widget'ta siyah kutu oluşur).
- **Özel UI Bileşenleri:**
  - Ana ekran 4 katmanlı hiyerarşi: Üst Durum → Hero araç alanı → 5 ikonlu Hızlı Aksiyon Şeridi → her öğesi ayrı hafif Liquid Glass kartı olan İkincil Liste.
  - ABRP tarzı geçmiş/grafik deneyimi: harita + çoklu seri seçilebilen senkronize zaman/mesafe grafikleri (`TripDetailView.swift`, `ChargeDetailView.swift`, `ChartsView.swift`).

---

## 5. Self-Hosted Sunucu Mimarisi (`server/`)

### Dosya Haritası
- `server/app/config.py` — `ServerConfig` ve `load_config()` (tüm env değişkenleri ve varsayılanlar)
- `server/app/db.py` — `Database` sınıfı, SQLite WAL modu, **10 tablo** şeması, idempotent `_migrate_schema()`, `merge_minute()`, `sync_page()`, kullanıcı/oturum/cihaz anahtarı/araç/yedek yönetimi
- `server/app/security.py` — şifre hashleme, AES-256-GCM kimlik şifreleme, SHA-256 token/anahtar hashleme, cihaz anahtarı üretimi
- `server/app/live_hub.py` — İzleyici odaklı (viewer-driven) 1 Hz WebSocket merkezi (`LiveHub`), 61 alanlık `normalize_live_frame()`, `merge_vhal_over_sample()`, `frame_to_latest1hz()`, `allow_nan=False` RFC 8259 yayın, komut RPC yönlendirme (`5 sn`, `heated_seats` `10 sn`), yavaş/ölü izleyici tahliyesi
- `server/app/saic/regions.py` — SAIC API bölge uç noktaları (`TR` dâhil)
- `server/app/saic/crypto.py` — SAIC API istek/cevap kripto katmanı
- `server/app/saic/client.py` — `list_vehicles()`, `parse_vehicle_capabilities()`, `get_charging_settings()`, `execute_command()` (`_safe_int` korumalı) ve telemetri çekimi
- `server/app/saic/telemetry.py` — SAIC ham verisini güvenli sentinel kurallarıyla çözümleme
- `server/app/telemetry.py` — MG4Control 1 Hz batch/history alımı, artımlı `session_rollups` (`_rollup`), `samples` 1 dk kovaları (`db.merge_minute`), AC şarj birleştirme, `READY` sürüş sürekliliği, çakışma tekilleştirme, `reconcile_fragmented_sessions()`, `sanitize_mislabelled_batt_temp()`, düzeltilmiş `downsample_lttb()` ve iSmart uyku boşluğu birleştirmeli `get_charge_detail()`
- `server/app/cost.py` — AC/DC tarife ve yolculuk başlangıç anına (`at_ms`) kadar tamamlanan son 10 geçerli şarja (`cost_override = 1` dâhil) göre dinamik maliyet (`TL/kWh`)
- `server/app/poller.py` — 12V dostu adaptif SAIC sorgulayıcı (`mg4controlConnected` iken sorgu atlanır), `dataPaused`, `nextPollAt`, kademeli komut sonrası doğrulama sorguları `(6s, 15s, 26s)`, günlük otomatik yedek
- `server/app/main.py` — FastAPI `1.2.3` uygulaması, kimlik doğrulama, tüm REST + WebSocket uç noktaları, hafif `GET /api/v1/widget`, çift yönlü `POST /api/ingest/mg4control/pricing-sync`, katı komut parametre doğrulaması (`_validate_and_normalize_command_payload`), başlangıçta `reconcile_fragmented_sessions()`, `sanitize_vhal_placeholder_tyres()` ve tek seferlik `sanitize_mislabelled_batt_temp()`, ayrıca eski `MG4Control <= 2.7.3.0` bağlantılarında HTTP/WS `battTempC` süzme
- `server/app/web/{index.html,app.js,styles.css}` — OLED monokrom web paneli (`WS /api/v1/live/ws` canlı akış, `Şarjda Sorgu (dk)` ayarı ve SoC gruplamalı `binChargePointsBySoc` şarj eğrisi dâhil)
- `server/{Dockerfile,docker-compose.yml,Caddyfile,.env.example,requirements.txt,README.md}` — Konteyner ve Caddy otomatik HTTPS yapılandırması

### Ortam Değişkenleri ve Varsayılanlar (`config.py` / `.env.example`)
| Değişken | Varsayılan | Açıklama |
| --- | --- | --- |
| `MGT_DATA_DIR` | `./data` (Docker: `/data`) | SQLite, `.secret_key` ve `backups/` dizini |
| `MGT_DOMAIN` | `localhost` | Caddy otomatik HTTPS alanı (`sslip.io` / DuckDNS / özel alan) |
| `MGT_ADMIN_EMAIL` | `admin@mgtakip.local` | İlk kurulum admin e-postası |
| `MGT_ADMIN_PASSWORD` | `""` | İlk kurulum admin parolası (ilk oluşturma sonrası `.env` değişimi şifreyi sıfırlamaz) |
| `MGT_SECRET_KEY` | `""` | Opsiyonel AES-256-GCM anahtarı (boşsa `/data/.secret_key` otomatik üretilir) |
| `MGT_TZ` | `Europe/Istanbul` | Gece penceresi (`00:00–07:00`) ve 04:00 günlük yedek saati |
| `MGT_AC_PRICE_TRY` | `2.60` | Varsayılan AC tarife (`TL/kWh`) |
| `MGT_DC_PRICE_TRY` | `10.50` | Varsayılan DC tarife (`TL/kWh`) |
| `MGT_POLL_CHARGING_MIN` | `5` | Şarj sırasında (gece `00:00–07:00` dâhil) iSmart sorgu aralığı (`2–60` dk; 6 saat bayat koruma) |
| `MGT_POLL_IDLE_MIN` | `20` | Park hâlinde iSmart sorgu aralığı (dk, min 5) |
| `MGT_POLL_NIGHT_MIN` | `60` | Gece (`00:00–07:00`) iSmart sorgu aralığı (dk, min 15) |
| `MGT_MG4CONTROL_ACTIVE_WINDOW_MIN` | `5` | MG4Control canlı penceresi (bu süre içinde 1 Hz veri geldiyse iSmart sorgusu atlanır) |
| `MGT_MIN_TRIP_DISTANCE_KM` | `0.3` | Liste/özet/raporda gizlenecek kısa sürüş eşiği (`0.0–50.0` km) |
| `MGT_BACKUP_RETAIN` | `7` | Saklanacak en yeni gzip SQLite yedek sayısı |
| `MGT_DISABLE_BACKGROUND` | `0` | `1` ise arka plan polling ve yedek döngüleri kapanır |
| `MGT_DUCKDNS_SUBDOMAIN` / `MGT_DUCKDNS_TOKEN` | `""` | Yalnızca `--profile duckdns` kullanılırsa |

### SQLite Şeması (`server/app/db.py` — 11 Tablo, WAL Modu)
1. `users` (`id`, `email`, `password_hash`, `is_admin`, `created_at`)
2. `sessions` (`token_hash`, `user_id`, `name`, `created_at`, `last_used_at`)
3. `device_keys` (`id`, `label`, `key_prefix`, `key_hash`, `vin`, `created_at`, `last_used_at`, `revoked`) — yalnızca `/api/ingest/mg4control/*` yazma ve WS yetkisi
4. `kv` (`key`, `value`) — ayarlar (`settings`, `dataPaused`, `savedPlaces`, `tariffsUpdatedAt`, şifreli iSmart bilgileri vb.)
5. `vehicles` (`vin`, `name`, `brand`, `model`, `model_year`, `colour`, `series`, `battery_capacity_kwh`, `capabilities_json`, `active`)
6. `session_rollups` (`id`, `state`) — artımlı sürüş/şarj özet durumu (`v1.1.5+`)
7. `samples` (`vin`, `ts`, `source`, `json`, `revision`, PK `(vin, ts)`) — 1 dakikalık zenginleştirilmiş özet kovalar (`sensorTs` + revizyon imleci)
8. `trips` (`id`, `vin`, `source`, `start_ts`, `end_ts`, `distance_km`, `duration_s`, `start_soc`, `end_soc`, `consumed_kwh`, `regen_kwh`, `net_kwh`, `avg_kwh_per_100km`, `max_speed_kmh`, `avg_speed_kmh`, `ascent_m`, `descent_m`, `start_lat`, `start_lon`, `end_lat`, `end_lon`, `cost_try`, `unit_price_try`, `cost_source`, `outside_temp_avg_c`, `batt_temp_avg_c`, `soh_pct`, `profile_name`, `point_count`, `updated_at`)
9. `charges` (`id`, `vin`, `source`, `start_ts`, `end_ts`, `is_dc`, `start_soc`, `end_soc`, `peak_kw`, `avg_kw`, `energy_kwh`, `duration_s`, `lat`, `lon`, `batt_temp_start_c`, `batt_temp_end_c`, `batt_temp_max_c`, `outside_temp_c`, `cost_try`, `unit_price_try`, `cost_override`, `cost_updated_at`, `currency`, `soh_pct`, `point_count`, `updated_at`)
10. `telemetry_1hz` (`vin`, `ts`, `trip_id`, `charge_id`, `lat`, `lon`, `heading`, `altitude_m`, `speed_kmh`, `power_kw`, `soc`, `range_km`, `odometer_km`, `voltage_v`, `current_a`, `batt_temp_c`, `outside_temp_c`, `inside_temp_c`, `consumed_kwh`, `regen_kwh`, `soh_pct`, `tyre_{fl,fr,rl,rr}_bar`, `tyre_{fl,fr,rl,rr}_temp_c`, `charging`, `is_dc`, `drive_mode`, `regen_level`, `hvac_setpoint_c`, `ready`, `ready_session_id`, PK `(vin, ts)`)
11. `pending_destinations` (vin, request_id, url, expires_at) — VIN başına en fazla bir bağlantı. Zaman aşımı sonraki teslim kontrolünde uygulanır.
    - İndeksler: `idx_samples_ts`, `idx_samples_revision` (UNIQUE), `idx_trips_vin_start`, `idx_charges_vin_start`, `idx_t1hz_trip`, `idx_t1hz_charge`, `idx_t1hz_ready_session`, `idx_t1hz_ready_latest`
    - `_migrate_schema()` her açılışta idempotent olarak `vehicles.capabilities_json`, `telemetry_1hz.ready`, `telemetry_1hz.ready_session_id`, `samples.revision`, `charges.cost_updated_at` sütunlarını ve indekslerini ekler.

### HTTP & WebSocket API Uç Noktaları (`server/app/main.py`)
- **Sağlık:** `GET /healthz` (`version: "1.2.3"`)
- **Send to MG** — `POST /api/v1/vehicles/{vin}/destination` (Bearer, JSON url). Kabul yalnızca sunucu kaydını doğrular. DiPlay teslimi için ayrı WebSocket onayı beklenir.
- **Mobil & Oturum:** `POST /api/mobile/login`, `POST /api/mobile/register`, `POST /api/v1/logout` (aktif WS oturumlarını da kapatır), `GET /api/mobile/sync` (`order=revision` ile `r:<rev>` imleci destekler; eski istemciler için zaman imleci korunur), `POST /api/mobile/action` (katı parametre doğrulaması → geçersiz/boşluklu/çelişkili girdide HTTP `400 invalid_param`; desteklenen komutlarda bağlıysa önce MG4Control WS'ye `requestId` ile yönlendirir, `5 sn` — `heated_seats` için `10 sn` — bekler; offline/kopma/zaman aşımında otomatik SAIC iSmart'a düşer; araç açık nedenle reddederse iSmart'a düşmez)
- **MG4Control Ingest (`X-Device-Key`):** `GET /api/ingest/mg4control/ping`, `POST /api/ingest/mg4control/batch`, `POST /api/ingest/mg4control/history` (boş `points` ile maliyet-override güncellemeleri `IndexError` olmadan çalışır), **`POST /api/ingest/mg4control/pricing-sync`** (çift yönlü LWW tarife ve oturum bazlı birim fiyat eşitleme; `updatedAt <= 0` varsayılan Avrupa değerlerini reddeder), **`WS /api/ingest/mg4control/ws`** (izleyici odaklı `stream` kontrolü, 1 Hz `live_frame`, `command`/`command_result` RPC, **`pricing_sync`** anlık push, `ping`/`pong`)
- **Canlı İzleyici Akışı (Bearer token):** **`WS /api/v1/live/ws`** (ilk mesaj `{"type":"auth","token":...,"vin":...}` — URL query'de token taşınmaz; `status`, 1 Hz `live_frame` ve **`pricing_updated`** yayını)
- **Widget Özeti (Bearer token):** **`GET /api/v1/widget`** (`< 1 KB`, sıfır aggregate SQL; `mg4control` seyrek örneklerini en yeni iSmart örneğiyle tamamlar ve `chargeRemainingTs` alanını kaynak zamanıyla döner)
- **Genel Bakış:** `GET /api/v1/overview` (araçlar, `latestSample` — `merge_vhal_over_sample`, `latest1hz` — `frame_to_latest1hz`, `mg4controlConnected`, `liveViewers`, `mg4controlLastSeenAt`, `mg4controlLive`, `poller`, `ismart`, `totals`, `storage`, `serverTime`)
- **Şarjlar:** `GET /api/v1/charges` (`cursor`/`nextCursor` sayfalama), `GET /api/v1/charges/compare`, `GET /api/v1/charges/{charge_id}`, `PATCH /api/v1/charges/{charge_id}/cost` (WS `pricing_sync` + `pricing_updated` push tetikler), `GET /api/v1/charges/{charge_id}/export`
- **Yolculuklar:** `GET /api/v1/trips` (`cursor`/`nextCursor` sayfalama), `GET /api/v1/trips/{trip_id}`, `GET /api/v1/trips/{trip_id}/export`
- **Batarya & Rapor:** `GET /api/v1/health`
- **Ayarlar & Araçlar:** `GET /api/v1/settings`, `PUT/PATCH /api/v1/settings` (`minTripDistanceKm`, `pollChargingMin` `2–60`, `dataPaused`, `savedPlaces`, tarifeler — değişimde `tariffsUpdatedAt` damgalanıp WS `pricing_sync`/`pricing_updated` gönderilir, polling aralıkları), `PATCH /api/v1/vehicles/{vin}` (görünen araç adı güncelleme)
- **SAIC iSmart & Cihaz Anahtarları:** `GET/POST/DELETE /api/v1/ismart`, `GET/POST /api/v1/device-keys`, `DELETE /api/v1/device-keys/{key_id}` (iptalde aktif WS bağlantısını düşürür)
- **Yedekler:** `GET/POST /api/v1/backups`, `POST /api/v1/backups/run`, `GET /api/v1/backups/{filename}`

### Kritik Sunucu Algoritmaları ve Güvenlik Değişmezleri
1. **SAIC Sentinel Çözümleme ve `cached` Kapı Koruması:** Kapı/cam/bagaj/kaput durumlarında **yalnızca `== 1` açık, `== 0` kapalıdır**. `2`, `3`, `15`, `255`, `-128`, `-1` ve benzeri uyku/geçersiz kodlar `None` döner (asla `> 0` kullanılmaz). Kısmi uyku örnekleri sensör bazında önceki geçerli değeri `None` ile ezmez. `source == "cached"` iken `decode_sample()` açıkça `0` (kapalı) gelen gövde alanlarını (`doorsOpen`, `doorsOpenMask`, `windowsOpen`, `windowsOpenMask`, `bonnetOpen`, `bootOpen`, `sunroofOpen`) korur; açık/sıfır dışı bayraklar ve `handbrake` `None` olarak maskelenir. Ek olarak `server/app/main.py` içindeki `_resolve_locked_cached_doors()`, `/api/v1/overview`, `/api/v1/widget` ve `/api/mobile/sync` yanıtlarında `source == "cached"` + `locked == 1` + `doorsOpen is None` durumunda sığ kopya üzerinde `doorsOpen: 0, doorsOpenMask: 0` döndürerek eski açık kapı durumunun kilitli araca yapışmasını engeller (`d3135df`).
2. **Donanım Yeteneği Otomatik Algılama:** `parse_vehicle_capabilities()` `vehicleModelConfiguration` verisini okuyup `vehicles.capabilities_json` içine kaydeder. Poller eski kayıtlar için tek seferlik `client.list_vehicles()` backfill yapar (`hasattr` korumalı).
3. **Şarj Akımı / Hedef SoC Koruma:** `charge_current` komutu gönderilirken mevcut `targetSoc` ve `currentLimitA` çifti korunur; eksikse `get_charging_settings()` ile geri okuma yapılır (`onBdChrgTrgtSOCReq: 0` gönderilmez). `"MAX"` ve `"0 A"` değerleri `0` / `acCurrentCode = 4` olarak normalize edilir; `acCurrentCode == 4` veya `chargeCurrentLimitLabel == "MAX"` durumunda eski `chargeCurrentLimitA` temizlenir (gecikmeli/kısmi kareler geri diriltemez).
4. **AC Şarj Oturum Birleştirme & Fatura Koruması:** `AC_CHARGE_SLEEP_GAP_MS = 120 dk`. 5 dakikayı aşan güç boşluklarında varsa ΔSoC yedeği kullanılır. Sunucu açılışında idempotent `reconcile_fragmented_sessions()` çalışır (`{"mergedCharges": int, "mergedTrips": int}`) ve `cost_override = 1` olan kayıtları ezmez.
5. **READY Süresince Sürüş Sürekliliği & Artımlı Özetler (`session_rollups`):**
   - `MG4Control` `v2.7.2.2+` için `ready` / `ready_session_id` bazlı oturum bütünlüğü korunur; farklı `ready_session_id`'ler birleştirilmez.
   - `v1.1.5+` ile sıralı 1 Hz yüklemelerde `session_rollups` son noktadan devam eder; geç gelen/düzeltilen kayıtlarda oturum baştan hesaplanır.
   - Tarihsel `trips` içe aktarımı (`history`), aynı zaman aralığındaki `mg4control` 1 Hz sürüşlerini ezmez (**`str(existing["id"]) in touched_trips or int(existing["point_count"] or 0) > 0`**).
6. **Zengin 1 dk `samples` Kovaları & Revizyon Senkronu:** MG4Control paketleri `db.merge_minute()` ile araç başına dakikada tek özette birleşir (`sensorTs` saklanır, aynı dakikadaki iSmart satırı ezilmez) ve `samples.revision` üzerinden sıralanır.
7. **Adaptif Poller & İzleyici Odaklı 1 Hz Canlı Akış (`live_hub.py`):** `dataPaused` durumunda veya `MG4Control` WebSocket ile canlı bağlıyken (`mg4controlConnected == True`) iSmart polling atlanır. Araç şarjdayken (`charging == 1`, en fazla 6 saatlik bayat korumalı) gece `00:00–07:00` dâhil `pollChargingMin` (varsayılan `5 dk`) hızında sorgular (`_loop` `min(60, min_interval)` uyur). En az 1 canlı izleyici varken araç `stream: {enabled: true, hz: 1}` alır ve `live_frame` SQLite'a saniyede bir yazılmadan doğrudan bellek içi `live_hub` üzerinden yayınlanır; yavaş/ölü izleyiciler tahliye edilir.
8. **AAOS VHAL Lastik Önyükleme Varsayılanı Filtresi (`94a9c96` → `d3135df`):** Park/uyku uyanışında (`speed_kmh < 2.0`) 4 lastik sıcaklığı birden `30.0 °C` (±0.1) ve her basınç alanı `None` veya `2.20 bar` (±0.01) geldiğinde `_is_vhal_placeholder_tyres()` / `normalize_point()` / `normalize_live_frame()` tüm 8 lastik alanını `None` yapar; hareket hâlinde veya farklı basınçtaki gerçek `30 °C` okumalar korunur. Açılışta idempotent `sanitize_vhal_placeholder_tyres(db)` eski `telemetry_1hz` ve `samples` satırlarını temizler.
9. **Sunucu Merkezi Komut Yönlendirme:** `climate_on`, `climate_off`, `defrost`, `heated_seats`, `steering_wheel_heat`, `battery_heat_on`, `battery_heat_off`, `target_soc`, `charge_current`, `charge_start`, `charge_stop` komutları `MG4Control` bağlıyken önce WS RPC ile araca gönderilir (`5 sn`, `heated_seats` `10 sn`). Başarılıysa `via: "mg4control", verified: true` + `liveState` döner. Offline/kopma/zaman aşımında otomatik SAIC iSmart'a düşer; araç açık kısıtla reddederse (`rejected`) iSmart'a düşülmez. `lock`, `unlock`, `tailgate`, `find_car` yalnızca iSmart'ta kalır.
10. **Hatalı `battTempC` (`0x2160f43c`) Temizliği, LTTB & Uyku Boşluğu Doldurma (`v1.2.1`):** `MG4Control <= 2.7.3.0`, araç içi şarj cihazının AC giriş akımını (`0x2160f43c`, Amper) batarya sıcaklığı olarak okuyordu; MG4 AAOS 9 VHAL ve iSmart API gerçek HV batarya sıcaklığı yayınlamaz. `sanitize_mislabelled_batt_temp(db)` tek seferlik `kv` bayrağıyla (`migration.sanitize_mislabelled_batt_temp_v1`) mevcut `telemetry_1hz`, `charges`, `trips`, `session_rollups` ve `samples` kayıtlarını temizler (sonradan gelebilecek gerçek OBD2/sentetik veriler korunur). Eski `MG4Control <= 2.7.3.0` bağlantılarından gelen HTTP/WS `battTempC` alanları sunucuda süzülür (`_is_legacy_batt_temp_version`). `downsample_lttb()` off-by-one kova hatası giderildi ve `get_charge_detail()` kafa ünitesi uyku boşluklarını 120 sn dışı `samples` (`charging == 1`, `chargingPowerKw > 0.05`) kayıtlarıyla doldurur.
11. **Çift Yönlü LWW Birim Şarj Fiyatı Eşitleme (`v1.2.2`):** Hem varsayılan AC/DC tarifeler (`StatsSettings.priceAc`/`priceDc` ↔ `acPriceTry`/`dcPriceTry`, `tariffsUpdatedAt`) hem oturum bazlı fiyat düzeltmeleri (`ChargeSession.tariffOverride` ↔ `charges.unit_price_try` / `cost_updated_at`, ±2 dk başlangıç eşleşmesi) zaman damgalı Last-Write-Wins ile eşitlenir. MG4Control'deki düzenlenmemiş varsayılan Avrupa değerleri (`priceUpdatedAtMs == 0`, `0.187 / 0.45 €`) sunucu TRY tarifelerini **asla** ezmez.

---

## 6. iOS Uygulaması & WidgetKit Mimarisi (`ios/App/`)

### Hedefler ve Giriş Akışı
- **Proje Üretimi:** `ios/App/project.yml` (XcodeGen; minimum iOS `17.0`, `SWIFT_VERSION: "5.0"`, `SWIFT_STRICT_CONCURRENCY: minimal`, `MARKETING_VERSION: "1.3.2"`).
- **Hedefler:** `App` (`com.mgtakip.app`) + gömülü `MgtWidgetExtension` (`com.mgtakip.app.widget`).
- **Giriş:** `ios/App/App/App.swift` (`MgtTakipApp`) → `@State private var store = MgtAppStore()`, `scenePhase == .active` iken `onAppBecameActive()` ve canlı WebSocket bağlantısı (`MgtLiveStreamClient`), `.background` iken WS kapatma + `AppDelegate.scheduleNextRefresh(isCharging: store.currentSample?.isCharging == true)`, `mgtakip://` derin bağlantı yönlendirmesi. (Demo modu `v1.1.5` ile tamamen kaldırıldı.)
- **Kök Görünüm:** `ios/App/App/Views/MgtRootView.swift` (`NavigationStack`, `MgtRoute` enum: `control`, `climate`, `charge`, `location`, `tripsHistory`, `drive`, `batteryReports`, `charts`, `schedule`, `settings`; üst bildirim bandı `MgtCommandStatusBanner` / `MgtToastBanner`; sheet'ler: `vehicleInfo`, `setup`, `privacy`, `legacyWeb`).

### Modül & Dosya Haritası
- **`ios/App/SharedCore/`** (hem `App` hem `MgtWidgetExtension` içinde derlenir):
  - `CarTheme.swift` — OLED monokrom tema token'ları ve Liquid Glass yardımcıları
  - `MgtSharedStore.swift` — `embedded.mobileprovision` üzerinden aktif App Group kimliğini otomatik çözer (SideStore/AltStore Team ID uyumlu); widget snapshot (`savedAt` damgalı), **`WidgetDiagnostics`** (`mgt.diag.v1`, 24 saatlik yenileme sayacı ve BG/LA/AppGroup tanıları), özel araç adı/görseli, senkron kuyruğu, bildirim tekilleştirme ve `CryptoKit.AES.GCM` şifreli `BackgroundSessionConfig`
  - `MgtServerModels.swift` — Sunucu DTO'ları (`MgtServerOverview`, **`MgtServerWidgetSummary`**, `MgtVehicleCapabilities`, `MgtServerSavedPlace`, `MgtServerPollerStatus`, `MgtServerIsmartSummary`, `MgtServerLatestSample` — 77 alan + `sensorTs`, `MgtServerLatest1Hz` — 73 `CodingKeys`, **`MgtServerLiveFrame`** — `merging(incoming:)` ile `MAX`/`charging == 0` temizleme korumalı, `MgtServerActionResponse`, `MgtServerSettings` — `pollChargingMin` dâhil, `MgtServerSettingsPatch` vb.)
  - `MgtServerClient.swift` — `deinit` içinde `finishTasksAndInvalidate()`, hafif **`fetchWidgetSummary(vin:timeoutSeconds:)`** (404 hâlinde `fetchOverviewQuick` yedeğine düşer), `requestServerPoll(vin:)`, `updateVehicleName(vin:name:)`, `GET /api/mobile/sync?order=revision`, `nextCursor` sayfalı `/api/v1/trips` ve `/api/v1/charges`
  - `MgtSaicCrypto.swift` — `src/core/saic/crypto.ts` birebir Swift portu (CI'da `ios/Scripts/verify_saic_crypto.swift` + `tests/saic-crypto-vectors.json` ile doğrulanır)
  - `MgtSaicClient.swift` — `async/await` yerel SAIC istemcisi, `capabilities` çözümü, `getChargingSettings(vin:)`, `executeCommand(..., knownTargetSoc:, knownCurrentLimitA:)`; `source == "cached"` iken sunucudaki gibi açıkça `0` (kapalı) gelen gövde bayraklarını koruyup sıfır dışı/açık bayrakları ve `handbrake` alanını `nil` yapar (`d3135df`)
  - `MgtChargingAttributes.swift` — ActivityKit Live Activity modeli/yöneticisi; **`syncAsync(with:)`** arka plan XPC güncellemelerini `await` eder, gerçek `snapshot.updatedAt` ölçüm saatini ve 30 dk `staleDate` kullanır, şarj bittiğinde `.immediate` kapatır ve tanıları kaydeder
  - **`MgtWidgetIntents.swift`** — `v1.2.2` ile `MgtWidgetExtension/` altından `SharedCore/`'a taşındı (`public`), böylece `LiveActivityIntent` hem `App` hem `MgtWidgetExtension` hedefinde derlenir
  - `MgtBackgroundCommandRunner.swift` — Widget butonları, Live Activity, ControlWidget, AppIntents ve `BGAppRefreshTask` için ortak motor; `refreshTelemetry()` hafif `fetchWidgetSummary` kullanır, `syncAsync` bekler, yalnızca değişim/15 dk üstünde `MgtVehicleWidget` zaman çizelgesini yeniler ve HTTP 200'de veri değişmemiş olsa da `ok: true` döner
- **`ios/App/App/Services/`:**
  - `MgtLiveStreamClient.swift` — Ön planda `URLSessionWebSocketTask` ile `/api/v1/live/ws` bağlantısı, ilk mesajda Bearer token auth, `status`/`live_frame`/`pricing_updated`/`pong` çözümleme, `4401` yarış koruması ve exponential backoff yeniden bağlanma
  - `MgtAppStore.swift` — Merkezi `@Observable` durum yöneticisi (`currentSample` 5 katmanlı birleştirme + canlı 1 Hz kareler, `currentLocation` canlı önceliği, `pricing_updated` WS olayı ile otomatik sunucu yenileme, `syncSharedBridgeAndWidget()` içinde `BackgroundSessionConfig` kaydının snapshot/reload öncesine alınması ve `lastWidgetReloadKey` tekilleştirmesi, şarj durumu geçişinde `AppDelegate.scheduleNextRefresh(isCharging:)` tetikleme, revizyon imleçli `syncServer()`, açılışta tek seferlik `migration.sanitize_mislabelled_batt_temp_v1` temizliği)
  - `MgtModels.swift` — `MgtVehicle` (`isMg4Series`, `hasSunroof`, `supportsRemoteWindows`, `hasEpb`), `MgtSample` (`sensorTs` + `observedAt(_:)`/`stamp(_:_:)`), `coalesced(with:)` kilitli-kapı koruması, `resolvedHandbrakeEngaged(for:)`
  - `MgtLocalDatabase.swift` — Yerel SQLite katmanı (`MgtDatabase.swift` değil!)
  - `MgtKeychain.swift` — Keychain yardımcıları
  - `MgtGeocodeCache.swift` — Ters konum (adres) önbelleği
  - `CarHaptics.swift` — UIKit dokunsal geri bildirim
- **`ios/App/App/Views/`:** `AuthViews.swift`, `MgtRootView.swift`, `HomeView.swift` (4 katman + canlı telefon→araç pusula oku + `VehicleInfoSheet`), `ControlView.swift`, `ClimateView.swift`, `ChargingView.swift`, `ChargeDetailView.swift`, `LocationView.swift` (sabit `car.fill` harita iğnesi + mesafe rozetinde canlı telefon→araç pusula oku + `"MG4Control 1 Hz"` rozeti), `TripsHistoryView.swift`, `TripDetailView.swift`, `DriveHistoryView.swift`, `BatteryReportsView.swift`, `ChartsView.swift`, `ScheduleView.swift`, `SettingsView.swift` (`Şarjda (2–60)` ayarı ve `Arka Plan Durumu` canlı tanı satırları).
- **`ios/App/App/` kök yardımcı:** `AppDelegate.swift` (`BGTaskSchedulerPermittedIdentifiers` üzerinden aktif `CFBundleIdentifier + "."` ön ekiyle dinamik `resolvedRefreshTaskId` — SideInstaller yeniden yazımına uyumlu, şarjdayken `5 dk` / boştayken `15 dk`, tek atımlık `TaskCompletionGate`), `SceneDelegate.swift`, `CapacitorView.swift`, `MgtBridgeViewController.swift`, `MgtMapSheetView.swift` (`MgtSheetLocationTracker` içinde `CLLocationManager` heading/magnetometre tabanlı `relativeBearingToCar`, `>= 5 m`, sabit `car.fill` iğnesi + mesafe hapında dönen ok), `AppIntents/MgtAppIntents.swift`.
- **`ios/App/MgtWidgetExtension/`:**
  - `MgtVehicleWidget.swift` — `systemSmall`, `systemMedium`, `systemLarge`, `accessoryCircular`, `accessoryRectangular`, `accessoryInline`. Sunucu modunda `getTimeline()` `fetchWidgetSummary` (9 sn) kullanır, `savedAt < 20 sn` ise mükerrer ağ isteğini atlar, `MgtLiveActivityManager.sync` çağrısı kaldırılmıştır ve akıllı 24 saatlik bütçe hızlandırması uygular (aktif şarj/sürüş/klima: `<35 → 5 dk`, `<48 → 10 dk`, `>=48 → 15 dk`; boş gündüz: `30 dk`; boş gece `00–07`: `60 dk`). Yenile butonu **yoktur**.
  - `MgtChargingLiveActivity.swift` — Kilit ekranı şarj kartı + Dynamic Island; gerçek ölçüm saati (`HH:mm`, `isStale || > 30 dk` durumunda `CarTheme.heating`). Yenile butonu veya yapay/tahmini ilerleme çubuğu **yoktur**.
  - `MgtControlWidgets.swift` — `@available(iOS 18.0, *)` Denetim Merkezi (Kilitle, Klima, Şarj)
  - `MgtWidgetBundle.swift`
- **`ios/App/App/Plugins/` (9 Capacitor Eklentisi — yedek `legacyWeb` sheet için):** `MgtBackgroundPlugin`, `MgtExternalPlugin`, `MgtHapticsPlugin`, `MgtLocalDbPlugin`, `MgtLocationPlugin`, `MgtNotificationsPlugin`, `MgtSecureStorePlugin`, `MgtVoicePlugin`, `MgtWidgetPlugin`.
- **Yedek Web Katmanı:** `src/`, `shared/`, `capacitor.config.ts`, `vite.config.ts`, `index.html`. (React 19 + Vite + TypeScript; demo modu kaldırıldı; ana uygulama artık native SwiftUI'dır.)

### Önemli iOS Davranış Ayrıntıları
- **`currentSample` 5 Katmanlı Birleştirme:** `currentSamples` + `serverOverview.latestSample` + `serverOverview.latest1hz` + `serverHealth.tyres`/`latestSohPct` + canlı WebSocket `MgtServerLiveFrame` (`sensorTs` öncelikli, `MAX` / `charging == 0` temizleme korumalı).
- **Komut Gönderimi:** Gerçek modda sahte iyimser durum (fake optimistic toggle) **yoktur**. Sunucu `via: "mg4control", verified: true` döndüğünde 1–2 sn içinde doğrudan doğrulanır; araç açık nedenle reddederse red mesajı gösterilir. iSmart'a düşüldüğünde kademeli doğrulama gecikmeleri:
  - Sunucu modu: `[(7, false), (9, false), (12, true), (17, true)]` (`(saniye, forcePoll)`)
  - Yerel mod: `[(8, false), (14, false), (22, false)]`
- **Opsiyonel Alanlar:** `MgtServerOverview.poller` (`MgtServerPollerStatus?`) ve `MgtServerOverview.ismart` (`MgtServerIsmartSummary?`) opsiyoneldir; her kullanımda güvenli unwrap zorunludur. `MgtServerStorage.dbSizeBytes` doğrudan `Int64`'tür.

---

## 7. Araç İçi `MG4Control_modified` Fork'u (`sensoyg/MG4Control_modified`)

- **Temel:** `SliDeeN/MG4Control` fork'u, `applicationId = "com.mg4.control"`, `minSdk = 28` (AAOS 9), `targetSdk = 34`, flavor'lar: `online` ve `offline`.
- **Güncel Sürüm:** `v2.7.3.3` (`versionCode = 32`, commit `32ea278e`, tag `v2.7.3.3`).
- **`cloudsync/` Paketi (`app/src/main/java/com/mg4/control/cloudsync/` + flavor kaynakları):**
  - `CloudSyncConfig.kt` — Sunucu URL'i, `X-Device-Key` (yalnızca yazma yetkili), VIN, gönderim aralığı (`15s` / `30s` / `60s`), **`allowRemoteCommands`** (varsayılan `true`)
  - `CloudSyncProtocol.kt` — `PROTOCOL_VERSION = "2.7.3.3"`, WebSocket mesaj şeması (`hello`, `stream`, `live_frame`, `command`, `command_result`, **`pricing_sync`, `destination`, `destination_ack`**, `ping`/`pong`), `buildPricingSyncRequestJson`, `parsePricingSyncResponse` (saf Kotlin + `org.json`, sıfır OkHttp/Gson), `evaluateCommandSafety()` ve `parseAcCurrentCode()`
  - `CloudSyncLiveCollector.kt` — 1 Hz tam VHAL canlı kare toplayıcı ve uzaktan komut yürütücü (`heated_seats` çift paralel koltuk yazımı)
  - `src/online/.../CloudSyncWsClient.kt` — **`com.squareup.okhttp3:okhttp:4.12.0`** yalnızca `onlineImplementation` olarak ekli; kalıcı WS, `X-Device-Key` başlığı (loglarda maskeli), exponential backoff
  - `src/offline/.../CloudSyncWsClient.kt` — Sıfır ek bağımlılıklı no-op eşdeğer (`offline` APK boyutu ve izolasyonu korunur)
  - `CloudSyncPayload.kt` — Telemetri noktası serileştirme (`ready`, `readySessionId`, `isVhalBootPlaceholderTyres()`) ve `buildHistoryJson(..., overrideMeta)` (`costUpdatedAt` ve tutar olmasa bile açık `tariffOverride` → `unitPriceTry` desteği)
  - `CloudSyncQueue.kt` — Çevrimdışı dayanıklı SQLite kuyruğu
  - `CloudSyncTransport.kt` — gzip sıkıştırmalı `POST /api/ingest/mg4control/{batch,history,pricing-sync}` (`maxResponseChars` destekli; `pricing-sync` için `131_072`) ve `GET /ping`
  - `CloudSyncManager.kt` — Ayrı `uploader` `HandlerThread`, **`syncPricing(context)`** (`startIfEnabled`, WS `onOpen`, şarj sonu, `StatsFragment` fiyat düzenlemesi/override ve `ChargeMonitor.fixerPrix` anlarında tetiklenir), `IncomingWsMessage.PricingSync` anlık uygulama, `wsGeneration`/`latestConnId` koruması
  - `StatsStore.kt` — `KEY_PRICE_UPDATED_AT`, `KEY_TARIFF_OVERRIDE_TS`, `priceUpdatedAtMs()`, `saveSettings` (yalnızca fiyat değişince zaman damgalar), `applyRemoteTariffs()` (LWW + `"€" → "₺"` dönüşümü), `tariffOverrideMeta()`, `overrideTariff(..., updatedAtMs)` ve `applyRemoteChargeOverrides()` (±2 dk eşleşme, LWW set/clear)
  - `CloudSyncDialog.kt` — Araç içi bulut eşitleme ayar penceresi (`Test Et`, `Dosyadan Al`, `Şablon Yaz`, **"Uzaktan Komutlara İzin Ver"** anahtarı, `WS bağlı` / `1 Hz canlı` göstergeleri)
- **Fork-Only OTA Güncelleme (`app/src/main/java/com/mg4/control/update/`):**
  - `UpdateChecker.kt` → `https://api.github.com/repos/sensoyg/MG4Control_modified/releases/latest` (upstream GitLab fallback kaldırıldı; böylece resmi sürüm `cloudsync` modülünün üzerine yazmaz)
  - `UpdateDialogManager.kt` → `https://github.com/sensoyg/MG4Control_modified/releases/latest`
- **AAOS 9 Platform İmzalama (`sharedUserId=android.uid.system`):**
  - Sertifika parmak izi (herkese açık AOSP platform anahtarı):
    - `SHA-256: C8:A2:E9:BC:CF:59:7C:2F:B6:DC:66:BE:E2:93:FC:13:F2:FC:47:EC:77:BC:6B:2B:0D:52:C1:1F:51:19:2A:B8`
    - `serial: B3998086D056CFFA`
  - **Kritik:** `enableV1Signing = true`, `enableV2Signing = true`, `enableV3Signing = true` olmak zorundadır (AAOS 9 `getPackageArchiveInfo()` yalnızca v2 imzalı APK'yı OTA'da reddeder).
  - GitHub Actions Secrets: `MG4_KEYSTORE_BASE64`, `MG4_KEYSTORE_PASSWORD`, `MG4_KEY_ALIAS`, `MG4_KEY_PASSWORD`.

---

## 8. Oracle Cloud Sunucu Operasyon Rehberi

- **VM Profili:** Oracle Cloud Always Free `VM.Standard.E2.1.Micro` (Oracle Linux 9 x86_64, `eu-amsterdam-1`, 1 GB RAM + **2 GB `/swapfile`**, SELinux **Enforcing**).
- **1. Adım — Windows PowerShell SSH Bağlantısı (keepalive zorunlu):**
  ```powershell
  ssh -o ServerAliveInterval=30 -i "$env:USERPROFILE\Downloads\mg.key" opc@<SUNUCU_IP>
  ```
- **2. Adım — Çalışan sunucuda yedekli güncelleme** (ilk kurulum için kullanılmaz)

  WAL modunda yalnız ana dosyayı kopyalamak son kayıtları atlayabilir. Aşağıdaki komut çalışan API konteynerinde SQLite Backup API ile tutarlı bir kopya oluşturur. Kaynak açılamazsa, yedekleme veya bütünlük denetimi başarısız olursa güncelleme durur.

  ```bash
  cd ~/mg_takip_ios/server && sudo chcon -Rt container_file_t data Caddyfile && docker compose exec -T api python -c 'import sqlite3,tempfile,os,sys; src=sqlite3.connect("file:/data/mgtakip-server.sqlite?mode=ro",uri=True); src.execute("SELECT 1 FROM users LIMIT 1"); fd,path=tempfile.mkstemp(dir="/data/backups",prefix="pre-update-",suffix=".sqlite"); os.close(fd); dst=sqlite3.connect(path); src.backup(dst); src.close(); result=dst.execute("PRAGMA integrity_check").fetchall(); dst.close(); result==[("ok",)] or sys.exit(1); print("OK",path)' && git pull --ff-only origin main && sudo chcon -Rt container_file_t data Caddyfile && docker compose up -d --build && docker compose logs --tail=25 api
  ```

  Yalnızca `OK` ile yazdırılan yolu kullanın. VM'deki `server/data/backups/pre-update-*.sqlite` dosyası sıkıştırılmamıştır. Aşağıdaki `gunzip` işlemi sadece günlük gzip yedekleri içindir. Manuel kopyalar otomatik silinmez. Disk alanını kontrol edin ve yedeği güvenli bir yerde saklayın.
- **Sağlık & Log Kontrolü:**
  ```bash
  cd ~/mg_takip_ios/server && docker compose ps && docker compose logs --tail=40 api && curl -s https://<YOUR-DOMAIN>/healthz
  ```
- **İlk Kurulum / Bakım Notları (`.agents/skills/mg4-release-ops/SKILL.md`):**
  - 1 GB RAM'de `dnf` kilitlenmesini önlemek için büyük depoları kapatın:
    `sudo dnf --disablerepo="*ksplice*,*oci_included*,*UEKR*" --setopt=install_weak_deps=False install -y git docker-ce docker-ce-cli containerd.io docker-compose-plugin`
  - İlk kurulumda izin ve SELinux: `sudo chown -R 1000:1000 data && sudo chcon -Rt container_file_t data Caddyfile`
  - `firewalld` kural değişikliğinden (`http`/`https`) sonra Docker iptables zincirleri için: `sudo systemctl restart docker`
  - Admin şifre sıfırlama: `ensure_admin_user` yalnızca kullanıcı yokken ekleme yapar; sonraki değişikliklerde `mgtakip-api` konteyneri içinde `app.security.hash_password` ile `users.password_hash` güncellenir.
  - Yedekten geri yükleme: `docker compose stop api` → `gunzip -c data/backups/<DOSYA>.sqlite.gz > data/mgtakip-server.sqlite` → `-wal`/`-shm` sil → `sudo chown 1000:1000 data/mgtakip-server.sqlite` → `docker compose start api`.

---

## 9. CI/CD, Dağıtım ve SideStore Akışı

### `sensoyg/mg_takip_ios`
- **`.github/workflows/ios-build.yml`** (`main` push — `server/**` ve `server-checks.yml` hariç, `v*` tag, `workflow_dispatch`):
  1. `web-checks` (`ubuntu-latest`, Node 24): `npm ci`, `npm run typecheck`, `npm test`, `npm run build:web`, `npx cap copy ios`
  2. `build-ios` (`macos-26-intel`, Xcode 26.x / iOS 26 SDK): `verify_saic_crypto.swift`, `xcodegen generate --spec ios/App/project.yml`, imzasız Release `.app` → `MG-Takip-iOS.ipa` + `MG-Takip-iOS-<ver>-b<build>.ipa` doğrulama
  3. GitHub Release `latest` güncelleme + `tools/update-altstore-source.mjs` ile `docs/source.json` bot commit'i (`[skip ci]`).
- **`.github/workflows/server-checks.yml`:** `pytest server/tests -v`.
- **Dikkat:** `ios-build.yml` başarılı olduğunda bot `docs/source.json` dosyasına commit atar; sonraki yerel `git push` öncesinde `git pull --rebase origin main` çalıştırın.

### `sensoyg/MG4Control_modified`
- **`.github/workflows/tests.yml`:** Tüm `online` + `offline` JVM birim testleri (`./gradlew testOnlineDebugUnitTest testOfflineDebugUnitTest --no-daemon`).
- **`.github/workflows/security.yml`:** Güvenlik taraması (`SAST`, `OWASP`, `gitleaks`, `check-permissions.sh`).
- **`.github/workflows/release.yml`:** `v*` tag push (geçici `branches: [main]` ve sabit sürüm dizesi temizlendi) → `cloudsync` yayın öncesi testleri (`--tests "com.mg4.control.cloudsync.*"`, ilgisiz yukarı akış UI dalgalanmalarının release'i bloke etmesini önlemek için) → platform imzalı `MG4Control-online-<ver>.apk` + `MG4Control-secure-<ver>-offline.apk` → imza şeması doğrulaması (`v1/v2/v3` + exact `c8a2e9bccf...` digest) → GitHub Release yayını → araç içi OTA.

---

## 10. Doğrulama Komutları

Her kod değişikliğinden sonra çalıştırın:

```bash
# 1. Sunucu testleri (son doğrulama: 92 passed)
pytest server/tests -v

# 2. Web / TS tip ve birim testleri (son doğrulama: 5 dosya, 16 passed)
npm run typecheck && npm test

# 3. Araç görselleri 32-bit RGBA ve şeffaf köşe kontrolü (4 dosya: mg4_hero x2, mg4_control, mg4_climate)
python3 - <<'PY'
import glob
from PIL import Image
for path in sorted(glob.glob("ios/App/*/Assets.xcassets/**/mg4_*.png", recursive=True)):
    im = Image.open(path)
    w, h = im.size
    corners = [im.getpixel((0, 0)), im.getpixel((w-1, 0)), im.getpixel((0, h-1)), im.getpixel((w-1, h-1))]
    alphas = [c[3] if len(c) == 4 else 255 for c in corners]
    print(f"{path}: mode={im.mode} size={w}x{h} corner_alphas={alphas}")
    assert im.mode == "RGBA" and alphas == [0, 0, 0, 0], f"Hatalı asset: {path}"
PY

# 4. MG4Control_modified birim testleri (flavor seçimi zorunlu!)
# ./gradlew testOnlineDebugUnitTest testOfflineDebugUnitTest --no-daemon
# (Kısıtlı sandbox'larda Maven Central HTTP 429 verebilir; yerel offline: ./gradlew compileOfflineDebugKotlin compileOfflineDebugUnitTestKotlin --offline --no-daemon)
```

---

## 11. Öğrenilmiş Tuzaklar ve Kritik Uyarılar

1. **`macos-26` arm64 kuyruk zaman aşımı:** iOS CI için varsayılan runner `macos-26-intel` olmalıdır (Xcode 26.x / iOS 26 SDK).
2. **SwiftUI opsiyonel alanlar ve type-checker timeout:** `MgtServerOverview.poller` ve `.ismart` opsiyoneldir; `?` ile açılmadığında `SettingsView.body` gibi büyük yapılarda derleyici "unable to type-check this expression in reasonable time" hatası verir. Karmaşık bölümleri ayrı `private var` / `@ViewBuilder private func` olarak ayırın (`511eac9` düzeltmesi).
3. **`reconcile_fragmented_sessions()` dönüş anahtarları:** `{"mergedCharges": int, "mergedTrips": int}` şeklindedir (`chargesMerged` değildir).
4. **Aynı batch içinde `history` vs 1 Hz sürüş çakışması:** `server/app/telemetry.py` içinde yeni açılan 1 Hz sürüşün `point_count` değeri döngü sırasında henüz `0` olabilir; `str(existing["id"]) in touched_trips or int(existing["point_count"] or 0) > 0` kontrolü olmadan `mg4control_history` üzerine yazar.
5. **Opak RGB araç PNG'leri:** Alfa kanalı olmayan PNG'ler widget'larda siyah kare kutu oluşturur.
6. **SAIC sentinel kodları:** `2`, `3`, `15`, `255`, `-128`, `-1` değerleri "açık" değil `nil`/`None` (uyku/geçersiz) anlamına gelir; asla `> 0` kullanmayın.
7. **Yerel DB dosya adı:** `ios/App/App/Services/MgtLocalDatabase.swift` (`MgtDatabase.swift` değildir).
8. **AAOS 9 OTA imzası:** Yalnızca `v2` imzalı APK'lar araç içi OTA tarafından reddedilir; `v1 + v2 + v3` zorunludur ve upstream GitLab fallback kapalı kalmalıdır.
9. **Oracle Linux 9 SELinux & düşük RAM:** Her `data`/`Caddyfile` değişiminde `chcon -Rt container_file_t data Caddyfile`; `dnf` komutlarında `--disablerepo="*ksplice*,*oci_included*,*UEKR*"`.
10. **Gradle flavor belirsizliği:** `MG4Control_modified` içinde `testDebugUnitTest` değil `:app:testOnlineDebugUnitTest` / `:app:testOfflineDebugUnitTest` çalıştırın.
11. **Docs commit'lerinde `[skip ci]`:** Unutulursa gereksiz 7 dk macOS derlemesi tetiklenir.
12. **Eski `ARCHITECTURE.md`:** Capacitor/hibrit mimarisini anlatır; güncel SwiftUI + FastAPI + MG4Control mimarisi için daima `AI_HANDOFF.md` kullanın.
13. **SQLite `SCHEMA_SQL` içinde sonradan eklenen sütunlara indeks:** `Database.__init__()` önce `SCHEMA_SQL`, sonra `_migrate_schema()` çalıştırır. Mevcut üretim veritabanında henüz bulunmayan sütunlara (ör. `telemetry_1hz.ready_session_id`) `SCHEMA_SQL` içinde `CREATE INDEX` yazılırsa açılışta `OperationalError: no such column` hatası oluşur ve konteyner `unhealthy` kalır. Bu indeksler daima `_migrate_schema()` içinde `ALTER TABLE` sonrasında oluşturulmalıdır (`15a5da4` düzeltmesi).
14. **MG4 AAOS VHAL sahte lastik varsayılanı (`2.20 bar` veya kısmi `None/0` + `30 °C`):** Araç park/uyku uyanışında TPMS CAN çerçeveleri gelmeden önce 4 lastiğe birden `30 °C` ve basınçlara `220 kPa` (`2.20 bar`, float32 `2.200000047683716`) veya başlatılmamış `None`/`0` (ör. `[None, 2.2, 2.2, 2.2]`) döndürebilir. İlk filtre (`94a9c96`) 4 basıncın da dolu olmasını şart koştuğundan kısmi `None` satırları kaçmıştı. `d3135df` ve `MG4Control_modified v2.7.2.4` (`a61c99c6`) ile yalnızca `speed_kmh < 2.0` ve 4 sıcaklığın tamamı `30 °C` iken her basınç `None`/`0`/`!in 50..600` veya `2.20 bar` olduğunda filtrelenir ve açılışta temizlenir.
15. **`source == "cached"` maskelemesinin eski açık kapıyı yapıştırması & `clearLocalCache()`:** Eski `decode_sample()` tüm gövde bayraklarını `source == "cached"` iken `None` yaptığından `MgtSample.coalesceLastValid()` kilitli (`locked == 1`) araçta eski bir canlı çıkış örneğine gidip `"Sol ön kapı açık"` durumunu kalıcı olarak yapıştırıyordu. `d3135df` (`v1.1.4`) hem sunucu/iOS'ta açıkça `0` (kapalı) gelen bayrakları koruyarak hem `_resolve_locked_cached_doors()` / `MgtSample.coalesced(with:)` kilitli-kapı korumasıyla bu sorunu çözer. Ayrıca `clearLocalCache()` artık `profile.serverCursor` + bellek içi `serverOverview`/`serverHealth`/`serverTrips`/`serverCharges` durumlarını da temizleyip sunucu modunda `refreshNow(force: true)` tetikler.
16. **Düz JUnit 4 testlerinde `org.json.JSONObject` stub NPE (`CloudSyncWsClientTest`):** `app/build.gradle.kts` içinde `isReturnDefaultValues = true` ve `org.json:json` bağımlılığı olmadığından Robolectric kullanmayan testlerde `CloudSyncProtocol.buildHelloJson`/`parseIncoming` çağrıları `NullPointerException` üretir. Bu testlerde ham JSON dize sabitleri kullanın (veya `@RunWith(RobolectricTestRunner::class)` ekleyin).
17. **Yukarı akış Robolectric zamanlama dalgalanmaları (`FloatingButtonsPageTest`, `NewYearDialogTest`):** `FloatingProfiles.kt`'deki 300 ms `HandlerThread` yarışı ve yılbaşı günü tarih bağımlılığı `release.yml` içinde 1.891 testin tekrar çalıştırılması hâlinde rastgele release düşmelerine yol açabilir. Bu nedenle `tests.yml` ana dalda tüm testleri koştururken `release.yml` yayın öncesi adımı `com.mg4.control.cloudsync.*` paketine kapsamlandırılmıştır (`ad3940ea`).
18. **Swift Charts `.interpolationMethod(.monotone)` ve tekrarlayan/dar X ekseni taşması:** Ham zaman serisi noktaları doğrudan `x: SoC` üzerine `.monotone` spline ile çizildiğinde ve `.chartPlotStyle { $0.clipped() }` olmadığında, aynı veya salınan `SoC` değerleri (ör. `%75–%80` arası) eğriyi dikeyde ekranın üstüne/gezinti çubuğunun arkasına taşırır. Tüm Swift Charts görünümlerinde `.linear` interpolasyon, `.chartPlotStyle { $0.clipped() }` + `.clipped()`, sıkıştırılmış/gruplanmış X değerleri ve aynı ms zaman damgası birleştirmesi zorunludur (`4538375`).
19. **`0x2160f43c` HV batarya sıcaklığı değil, AC giriş akımıdır (`A`):** MG4 SAIC `VehicleChargingBinder` / `CarBMSManager` referansında `0x2160f43c` = `getAcCurrent()` (A), `0x2160f43d` = `getAcVoltage()` (V) değeridir. AC şarj dışında `0.0`, AC şarjda ise çekilen amper (ör. `5.6` → `15` → `0.0`) gelir. MG4 AAOS 9 VHAL ve SAIC iSmart API HV batarya sıcaklığı yayınlamaz; bu yüzden `EnergyReader.batteryTempC()` `null` döndürür (`ec07850a`), eski kayıtlar tek seferlik `sanitize_mislabelled_batt_temp()` (`migration.sanitize_mislabelled_batt_temp_v1`) ile temizlenir ve eski `MG4Control <= 2.7.3.0` bağlantılarından gelen `battTempC` sunucuda süzülür.
20. **SideInstaller `BGTaskSchedulerPermittedIdentifiers` ön ek yeniden yazımı:** `FrizzleM/SideInstaller`, yeniden imzalama sırasında `com.mgtakip.app.<TEAM_ID>.refresh` değerini `"com.mgtakip.app.refresh"` önüne ekler. Sabit ID kaydetmek `BGTaskScheduler` hatasına yol açar; `AppDelegate.resolvedRefreshTaskId` çalışma zamanında `Bundle.main.bundleIdentifier + "."` ön ekiyle eşleşen kimliği seçer (`v1.2.2`). Ayrıca SideInstaller OTA sonrasında `installd` eski `Info.plist` önbelleğini tutarsa **Ayarlar → Arka Plan Durumu** uyarısı görünür; tek seferlik **sil → telefonu yeniden başlat → tekrar kur** işlemi `BGAppRefreshTask` kaydını etkinleştirir.
21. **`ingest_history` içinde boş `points` + maliyet override çökmesi:** `server/app/telemetry.py` içinde mevcut 1 Hz şarj oturumuna yalnızca maliyet override (`points=[]`) uygulandığında `_recompute_charge_summary()` / `_recompute_trip_summary()` çağrıları `IndexError: list index out of range` üretebilir; `if points:` koruması zorunludur (`v1.2.2`).
22. **`/api/v1/widget` seyrek `mg4control` örneği eksik alanları:** `base_sample` doğrudan seyrek bir `mg4control` satırı olduğunda `targetSoc`, `locked`, `climateOn` gibi alanlar `None` kalabilir. `v1_widget` en güncel `mg4control` dışı örnekten `None` anahtarları `merge_vhal_over_sample` öncesinde doldurmalı ve `rem_source_ts` alanını korumalıdır (`v1.2.2`).
23. **Kısıtlı sandbox'larda Maven Central HTTP 429 & `FloatingButtonsPageTest.kt:356`:** Yerel Robolectric koşumu `org.robolectric:nativeruntime-dist-compat:1.0.16` indirirken HTTP 429 alabilir; ana/test derlemesi yerel doğrulandıktan sonra tam JVM test kapısı GitHub Actions `Tests` workflow'unda çalıştırılır. `FloatingButtonsPageTest.kt:356` aralıklı yukarı akış zamanlama dalgalanması gösterebilir (`--failed` yeniden denemesi yeşil geçer).

---

## 12. Sürüm ve Değişiklik Günlüğü (Kronolojik)

- **iOS `v1.0.x` (build 10 ve öncesi):** Capacitor hibrit başlangıç sürümü, SideStore/AltStore kurulumu, `gunConnected` tip düzeltmesi, `NSLocationWhenInUseUsageDescription` bildirimi.
- **Self-Hosted Sunucu (`2dc7dce`):** FastAPI + SQLite (WAL) + Caddy otomatik HTTPS + 1 Hz MG4Control ingest + adaptif iSmart poller + web paneli.
- **iOS `v1.1.0` (build 13, `0c1f0e6`, `7d1fb6c`):** Native SwiftUI geçişi, gerçek iOS 26 Liquid Glass (`macos-26-intel`), ABRP tarzı geçmiş/grafikler, self-hosted API bağlantısı, 6 donanım düzeltmesi.
- **Proje Kuralları (`3400e5e`):** `GEMINI.md` ve `.agents/skills/mg4-release-ops/SKILL.md` eklendi.
- **iOS `v1.1.1` (build 14, `e93aa52`):** Widget şeffaf siluetleri ve 4×2 boyut iyileştirmesi, doğrulama kuyruğu, 35+ grafik, adaptif polling ve hata düzeltmeleri.
- **MG4Control `v2.7.2.1` (`a980390a`):** `cloudsync` SQLite kuyruğu/gzip batch/UI + fork-only OTA yapılandırması + platform imzalı GitHub Release.
- **iOS `v1.1.2` (build 15, `ec608f4`):** Arka koltuk ısıtma arayüzü kaldırıldı, haritaya Tesla tarzı araç yön oku eklendi.
- **iOS `v1.1.3` (build 17, `d24f340` → `511eac9` → `11aeb98`) + MG4Control `v2.7.2.2` (`versionCode = 25`, `eb3169c4`):** 12 maddelik toplu düzeltme ve iyileştirme (CI: `53040712367`, `53041954948`, `53041280777`, `53041283302`, `53041280793`).
- **2026-12-31 (Doküman, `59448b3`, `[skip ci]`):** Çoklu yapay zeka devir teslim el kitabı `AI_HANDOFF.md` ve otomatik giriş dosyaları (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md` §5) eklendi.
- **2026-12-31 (Sunucu Düzeltme, `15a5da4`):** Eski üretim SQLite veritabanlarında `idx_t1hz_ready_session` indeksinin `ALTER TABLE` öncesinde oluşturulmaya çalışılması kaynaklı `unhealthy` açılış hatası giderildi (`pytest`: 59 passed, CI `Server Checks` `53044561138`).
- **2027-01-01 (Sunucu `94a9c96` + MG4Control `v2.7.2.3` / `versionCode = 26`, `c8ab7517`):** Park/uyku uyanışında AAOS VHAL'in 4 lastiğe yazdığı sahte `(2.20 bar / 30 °C)` varsayılanı filtrelendi (`pytest`: 60 passed, CI: `53105717376`, `53105826463`, `53105828993`, `53105826477`).
- **2027-01-01 (Sunucu + iOS `v1.1.4` build 18, `d3135df` → `5176fdd` + MG4Control `v2.7.2.4` / `versionCode = 27`, `a61c99c6`):** Kısmi başlatılmamış `[None, 2.2, 2.2, 2.2]` + `30 °C` VHAL filtresi ve `source == "cached"` + `locked == 1` kilitli kapı koruması + `clearLocalCache()` bellek içi sıfırlama (`pytest`: 61 passed, `npm`: 15 passed, 4/4 RGBA PNG, CI: `53109772145`, `53109772206`, `53109868361`, `53109870802`, `53109868374`).
- **2027-01-01 (Sunucu + iOS `v1.1.5` build 19, `80c9abc` → `16e5fdc` → `docs/source.json`: `97ff8a6` + MG4Control `v2.7.2.5` / `versionCode = 28`, `86c3daeb` → `26044560`):**
  - Demo modu SwiftUI, widget ve yedek web katmanından tamamen kaldırıldı.
  - `MgtBackgroundCommandRunner` iyimser güncellemesi kaldırıldı; doğrulama ham `live` örneğe bağlandı; `samples.revision` (`?order=revision`, `r:` imleci), artımlı `session_rollups` tablosu, `db.merge_minute()`, `nextCursor` geçmiş sayfalama, `sensorTs` sensör bazlı göreli ölçüm zamanı UI'ı ve fatura/maliyet koruması (`cost_override`, `at_ms` son 10 şarj) eklendi (`docs/STABILITY.md` oluşturuldu).
  - `MG4Control_modified`: ağ yüklemeleri `worker` thread'inden ayrılıp ayrı `uploader` `HandlerThread` üzerine taşındı.
  - CI doğrulama: `Server Checks` (`53131247766`, 18s), `Build MG Takip iOS IPA` (`53131247827`, 6m3s), `MG4Control` `Tests` (`53131032172`, 11m36s), `Security` (`53131032080`, 1m18s), `Release v2.7.2.5` (`53131032054`, 15m33s).
- **2027-01-01 (Sunucu + iOS `v1.2.0` build 20, `3f2f890` → `docs/source.json`: `639a643` + MG4Control `v2.7.3.0` / `versionCode = 29`, `4618d226` → `ad3940ea`):**
  - **İzleyici odaklı 1 Hz canlı akış:** Araç `WS /api/ingest/mg4control/ws` (`okhttp:4.12.0` yalnız `online`), iOS (`MgtLiveStreamClient.swift`) ve web paneli `WS /api/v1/live/ws` (Bearer token ilk mesajda) ile `server/app/live_hub.py`'ye bağlanır; izleyici varken SQLite kilitlenmeden bellek içi 1 Hz `live_frame` yayınlanır, yokken SQLite kuyruğu + 15–30 sn batch devam eder. `mg4controlConnected` iken iSmart poller atlanır.
  - **61 alanlık tam VHAL önceliği:** Klima (`climateOn`, `hvacSetpointC`, fan, AC, AUTO, ECO, ön/arka defrost, sirkülasyon, yön), ısıtma (koltuk/direksiyon/batarya), şarj fişi/hedef SoC/AC akım/port kilidi, kilit, kapı, vites, park, tek pedal, sürüş modu, rejen ve lastikler 1 Hz gelir (`MAX`/`charging == 0` temizleme koruması gecikmeli/kısmi karelere karşı hem sunucuda hem `MgtServerLiveFrame.merging`'de güçlendirildi).
  - **Sunucu merkezi komut yönlendirme & güvenlik:** Desteklenen konfor/şarj ayar komutları `POST /api/mobile/action` üzerinden önce WS RPC ile `MG4Control`'e gider (`5 sn`; `heated_seats` `10 sn`), offline/zaman aşımında iSmart'a düşer, araç açık kısıtla reddederse (hareket hâlinde şarj veya `allowRemoteCommands` kapalı) iSmart'a düşülmez. Geçersiz/boşluklu/sayısal olmayan parametreler HTTP `400 invalid_param` döner (`saic/client.py` `_safe_int` korumalı).
  - **iOS 1 Hz canlı harita:** Yeni ekstra kontrol butonu eklenmedi; `LocationView.swift` ve `MgtMapSheetView.swift` otomatik kamera takibi, tek dokunuşla yeniden kilitleme, canlı yön oku ve `"MG4Control 1 Hz"` OLED göstergesi aldı.
  - **CI temizliği:** `MG4Control_modified/.github/workflows/release.yml` geçici `branches: [main]`/`'v2.7.2.5'` kalıntılarından temizlendi ve yayın öncesi test adımı `com.mg4.control.cloudsync.*` paketine sınırlandı (`ad3940ea`).
  - **Doğrulama:** `pytest server/tests -v` **85 passed**, `node --check server/app/web/app.js` OK, `npm run typecheck && npm test` **5 dosya, 16 passed**, araç PNG RGBA/alpha **4/4**, `check-permissions.sh` OK, offline Gradle derlemesi `BUILD SUCCESSFUL`.
  - **CI doğrulama (5/5 yeşil):** `Server Checks` (`53200308138`, 26s), `Build MG Takip iOS IPA` (`53200308140`, 10m39s, `MG-Takip-iOS-1.2.0-b20.ipa` 8.641.007 B HTTP/2 200), `MG4Control` `Security` (`53204161600`, 1m0s), `Tests` (`53204161640`, 7m28s — önceki `4618d226` koşumu `53200304798` 7m52s da yeşil), `Release v2.7.3.0` (`53204164113`, 7m17s, `MG4Control-online-2.7.3.0.apk` 9.712.889 B & `MG4Control-secure-2.7.3.0-offline.apk` 9.327.514 B).
- **2027-01-01 (Sunucu + iOS `v1.2.1` build 21, `4538375` → `docs/source.json`: `bce1dcb` + MG4Control `v2.7.3.1` / `versionCode = 30`, `ec07850a`):**
  - **Grafik taşma & şarj eğrisi düzeltmesi:** `ChargeDetailView.swift` SoC gruplamalı medyan aktif `kW` + `SoC | Zaman` seçicisi + ayrı `socCurveChart`/`timeCurveChart` + daraltılmış X ekseni ile yeniden yazıldı; `server/app/web/app.js` `binChargePointsBySoc` eklendi. Tüm iOS grafiklerinde (`ChargeDetailView`, `TripDetailView`, `ChartsView`, `BatteryReportsView`, `ChargingView`, `DriveHistoryView`) `.monotone` kaldırılıp `.linear` + `.chartPlotStyle { $0.clipped() }` + `.clipped()` uygulandı; `HistoryPoint.deduplicateMonotonic`, `ChartsView.filteredSamples` ve `sohTrend` aynı ms kayıtlarını birleştirir.
  - **LTTB & uyku boşluğu doldurma:** `server/app/telemetry.py` `downsample_lttb()` off-by-one kova sınırı düzeltildi; `get_charge_detail()` kafa ünitesi uyku boşluklarını 120 sn dışı iSmart şarj `samples` satırlarıyla tamamlar.
  - **Hatalı `0x2160f43c` batarya sıcaklığı düzeltmesi:** `MG4Control_modified` içinde `EnergyReader.batteryTempC()` artık `null` döner (`EnergyProbe.kt` etiketi `"Courant d'entrée AC (A)"` oldu); sunucu açılışında tek seferlik `sanitize_mislabelled_batt_temp()` (`migration.sanitize_mislabelled_batt_temp_v1`) ve iOS açılışında eşlenik yerel temizlik çalışır; eski `MG4Control <= 2.7.3.0` bağlantılarından gelen `battTempC` HTTP/WS'de süzülür; boş batarya sıcaklığı kart/satır/hapları gizlenir.
  - **Doğrulama:** `pytest server/tests -v` **89 passed**, `node --check server/app/web/app.js` OK, `npm run typecheck && npm test` **5 dosya, 16 passed**, araç PNG RGBA/alpha **4/4**, Swift parantez dengesi **8/8**, `check-permissions.sh` OK, offline Gradle `BUILD SUCCESSFUL`.
  - **CI doğrulama (5/5 yeşil):** `Server Checks` (`53210827587`), `Build MG Takip iOS IPA` (`53210827665`, 7m32s, `MG-Takip-iOS-1.2.1-b21.ipa` 8.724.191 B HTTP/2 200), `MG4Control` `Security` (`53210502542`), `Tests` (`53210502579`, 12m35s), `Release v2.7.3.1` (`53210502641`, `MG4Control-online-2.7.3.1.apk` 9.712.441 B & `MG4Control-secure-2.7.3.1-offline.apk` 9.327.511 B, HTTP/2 200, v1+v2+v3 `c8a2e9bccf...`).

- **2027-01-02 (belge güncellemesi):** Bölüm 8 ve 13’te WAL uyumlu çevrimiçi yedek ve bütünlük denetimi eklendi. [Kararlılık notları](docs/STABILITY.md) güncellendi. Uygulama sürümleri değişmedi.
- **2027-01-02 (Sunucu + iOS `v1.2.2` build 22, `09b21db` → `docs/source.json`: `68939ec` + MG4Control `v2.7.3.2` / `versionCode = 31`, `33cc8340`):**
  - **Widget & Şarj Canlı Etkinliği otomatik yenileme:** Sunucuya `pollChargingMin` (`2–60`, varsayılan `5 dk`), şarj farkındalıklı `AdaptivePoller` (gece `00:00–07:00` dâhil, 6 sa bayat koruma) ve hafif `GET /api/v1/widget` (`< 1 KB`, seyrek `mg4control` örneklerini en güncel iSmart satırıyla tamamlar) eklendi. Widget (`MgtVehicleWidget`) 24 saatlik bütçe hızlandırması ve `20 sn` önbellek tekilleştirmesi kazandı; geçersiz `MgtLiveActivityManager.sync` çağrısı kaldırıldı. Canlı Etkinlik (`MgtChargingLiveActivity`) yenileme tuşu/yapay çubuk olmadan gerçek `HH:mm` ölçüm zamanını (`isStale || > 30 dk` → `CarTheme.heating`) gösterir. `MgtWidgetIntents.swift` `SharedCore/` altına (`public`) taşındı. `AppDelegate` dinamik `BGTaskSchedulerPermittedIdentifiers` çözümlemesi (SideInstaller ön ek uyumlu), `5 dk` şarj / `15 dk` boş, tek atımlık `TaskCompletionGate` ve **Ayarlar → Arka Plan Durumu** tanılama kartı eklendi.
  - **Telefondan araca canlı pusula oku:** Bozuk araç yön oku iptal edilip `CLLocationManager` GPS + magnetometre (`headingFilter = 3`, `distanceFilter = 5`) tabanlı `relativeBearingToCar` (`>= 5 m`) yön okuna geçildi (`HomeView`, `LocationView`, `MgtMapSheetView` mesafe hapları). Harita iğneleri sade sabit `car.fill` oldu.
  - **Çift yönlü LWW şarj birim fiyat eşitlemesi (`MG4Control` ↔ `MG Takip`):** Hem varsayılan AC/DC tarifeleri hem şarj bazlı `unit_price_try` / `tariffOverride` değerleri zaman damgalı LWW ile eşitlenir (`POST /api/ingest/mg4control/pricing-sync`, WS `pricing_sync` / `pricing_updated`, `ingest_history` override desteği). Düzenlenmemiş MG4Control varsayılanları (`priceUpdatedAtMs == 0`, `0.187/0.45 €`) sunucudaki TRY tarifelerini ezmez. Testlerde yakalanan iki sunucu hatası giderildi (`v1_widget` seyrek `mg4control` backfill ve `telemetry.py` boş `points` `IndexError` koruması).
  - **Doğrulama:** `pytest server/tests -v` **92 passed**, `npm run typecheck && npm test` **5 dosya, 16 passed**, araç PNG RGBA/alpha **4/4**, gizlilik taraması temiz. `MG4Control_modified` `online` + `offline` derlemeleri yerel geçti (Maven Central HTTP 429 nedeniyle tam Robolectric testleri CI'da çalıştırıldı).
  - **CI doğrulama (5/5 yeşil):** `Server Checks` (`53222955611`), `Build MG Takip iOS IPA` (`53222955533`, `web-checks` 24s + `build-ios` 6m58s, `MG-Takip-iOS-1.2.2-b22.ipa` 8.730.209 B, `sha256:64e9349b6f6302d6e2c1b0b9ea060a4c96a56951500673eb129a662744d5b52b`, HTTP/2 200), `MG4Control` `Security` (`53223061926`, 1m8s), `Tests` (`53223061956`, 11m35s — yeniden denemede yeşil; ilk koşumda ilgisiz `FloatingButtonsPageTest.kt:356` dalgalanması), `Release v2.7.3.2` (`53225677566`, 9m25s, `MG4Control-online-2.7.3.2.apk` 9.721.800 B `sha256:55907ebd235324d65668152fad8586523573093e56a8a87b03b2102aad64a917` & `MG4Control-secure-2.7.3.2-offline.apk` 9.328.644 B `sha256:139cc1f3394bf80b5817a020842653261f0ae4857d3179a4a484bfbd5521aa98`, HTTP/2 200, v1+v2+v3).

- **2027-01-02 — iOS 1.3.2** · Seçili araçta tam yenileme, GPS zamanları, uydu haritası, 3D batarya ve sürükleme iyileştirmeleri.
- **2027-01-02 — iOS 1.3.1** · Sayfalar arası tek 3D sahne, ilk kareden başlayan kamera geçişi ve yumuşatılmış zemin kenarları.
- **2027-01-02 — iOS 1.3.0** · İsteğe bağlı MG4 Studio, HD model, sabit üstten klima görünümü ve ayrı AC/DC şarj görselleri. Kurulum adımları bu belgenin başında.
- **2027-01-02 — Send to MG**. Sunucu 1.2.3 (`58189b3`), iOS 1.2.3 build 23 (`bf3be5b`, SideStore `4672fb3`), MG4Control 2.7.3.3 kod 32 (`8c2bf69f`). DiPlay güncellemesi gerekmiyor.
  - Server Checks 53229586093, iOS 53229044489, Android Tests 53230467099, Security 53230466974 ve Release 53230486987 başarılı. IPA, widget ve MG’ye Gönder AppIntent doğrulandı. SideStore SHA-256 özeti indirilen 8.735.932 baytlık dosyayla aynı.
  - Android lint için sadece 127.0.0.1 alanında includeSubdomains=false belirtildi. Tek seferlik release/send-to-mg-2.7.3.3 dalındaki akış main ile eşleşen 8c2bf69f sürümünü derleyip etiketledi. Normal tag yayın akışı main üzerinde değişmedi. İki APK da HTTP 200 ile indirildi. SHA-256 ve v1/v2/v3 imzaları doğrulandı, sertifika 2.7.3.2 ile aynı. Send to MG için online APK kullanılır.
  - Araçta fiziksel test ve kullanıcının sunucu dağıtımı bekleniyor.

## 13. Sonraki Adımlar / Açık Bekleyen İşler

1. **Yükseltme Sırası ve Saha Doğrulaması:**
   - **1) Oracle Cloud Sunucusu (v1.2.3)** Bölüm 8’deki WAL uyumlu yedekleme ve güncellemeyi uygulayın. pending_destinations tablosu otomatik oluşturulur.
   - **2) iPhone (v1.2.3)** SideStore kaynağını yenileyin. Aşağıdaki MG’ye Gönder kestirmesini tanımlayın.
   - **3) Araç (MG4Control online v2.7.3.3, versionCode 32)** Araç içi OTA ile güncelleyin. DiPlay sürümü değişmedi.
2. **Widget ve şarj canlı etkinliği:** `v1.2.2` ile bütçe hızlandırmalı otomatik yenileme, gerçek `HH:mm` ölçüm zamanı ve SideInstaller uyumlu dinamik `BGAppRefreshTask` devreye alındı. APNs push güncellemesi hâlâ yapılandırılmamış; cihazda saha doğrulaması bekleniyor.
3. **İleri Dönem Fikir (Başlanmadı):**
   - BLE dijital anahtar (önce SAIC/MG4 BLE protokolü ve iOS arka plan kısıtları açısından fizibilite değerlendirmesi gerekir).

## Send to MG — 2027-01-02 · iOS v1.2.3 ve MG4Control v2.7.3.3

- iPhone ve araç farklı ağlardayken bir harita bağlantısını mevcut DiPlay ABRP hedefine iletir. DiPlay değişmedi. Yerel kestirme çalışmaya devam eder. CarPlay'de navigasyonu otomatik başlatmaz.
- Sunucu oturumu ile iOS Kestirmeler'de yeni kestirme oluşturun. Paylaşım sayfasında göster seçeneğini açın, giriş türünü URL olarak ayarlayın. MG Takip → MG’ye Gönder eyleminin Harita bağlantısı alanına Kestirme Girişi'ni bağlayın. Ek App ID gerekmez. Kestirmenin yanıtı sunucunun isteği kabul ettiğini bildirir.
- Yetkili POST /api/v1/vehicles/{vin}/destination gövdesi tek bir url alanıdır. SQLite pending_destinations tablosu her VIN için yalnızca son bağlantıyı saklar. Geçerlilik 24 saat. Süresi geçen satırlar sonraki iletim kontrolünde temizlenir. Harita bağlantısı konum içerir, günlüklerde yazdırmayın.
- MG4Control online bulut eşitlemesi, uzaktan komut izni ve DiPlay ABRP açık olmalı. WebSocket hello içindeki acceptsDestination ile etkinleşir. Yeni hedefte veya bağlantı kurulduğunda destination gönderilir. Araç 127.0.0.1:8765/abrp-target üzerine form POST yapar. DiPlay kabul edince destination_ack ile sadece eşleşen kayıt silinir. Başlangıçta bağlantı reddedilirse yaklaşık 67 saniye içinde sınırlı yeniden deneme yapılır. Sürekli sorgu yoktur.
- Sunucu ve iki uygulama birlikte güncellenmeli. Fiziksel test için araç kapalıyken hücresel veriyle iki hedef paylaşın. Açılışta yalnızca sonuncunun rozete işlendiğini, tekrar bağlantıda geri gelmediğini ve yerel kestirmenin çalıştığını kontrol edin.
- Yerel doğrulama için 94 sunucu ve 16 web testi, typecheck ve web derlemesi geçti. DiPlay alıcısı, gerçek harita ayrıştırıcısı ve Android bağımlılıkları taklit edilmiş JVM denemesinde üç sağlayıcı aynı konumu verdi. Araçta ve iPhone’da fiziksel doğrulama bekleniyor.
