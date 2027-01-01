# MG Takip — Yapay Zeka Devir Teslim ve Proje El Kitabı (`AI_HANDOFF.md`)

> **Son Güncelleme:** 2027-01-01 (`sensoyg/mg_takip_ios` `5176fdd` / iOS `v1.1.4` build 18 · `sensoyg/MG4Control_modified` `a61c99c6` / `v2.7.2.4` versionCode 27)
> **Durum:** Tek doğruluk kaynağı (Single Source of Truth). Eski [ARCHITECTURE.md](ARCHITECTURE.md) hibrit/Capacitor döneminden kalmadır; güncel mimari ve operasyon detayları için **bu dosyayı** esas alın.

---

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
| **Öz-Sunucu (Self-Hosted)** | `sensoyg/mg_takip_ios` → `server/` | `main` (v1.1.4 ile uyumlu) | `d3135df` | FastAPI + SQLite (WAL) + Caddy 2 + Docker Compose | Oracle Cloud Always Free `VM.Standard.E2.1.Micro` (Oracle Linux 9, `eu-amsterdam-1`, 1 GB RAM + 2 GB `/swapfile`) |
| **iOS Uygulaması & WidgetKit** | `sensoyg/mg_takip_ios` → `ios/` | **v1.1.4 (build 18)** | `d3135df` (`docs/source.json`: `5176fdd`) | Native SwiftUI + iOS 26 Liquid Glass + WidgetKit / ActivityKit / ControlWidget / AppIntents + yedek Capacitor 9.2 web sheet | GitHub Actions (`macos-26-intel`) → GitHub Release `latest` → SideStore/AltStore (`docs/source.json`) |
| **Araç İçi Android (AAOS 9)** | `sensoyg/MG4Control_modified` | **v2.7.2.4 (`versionCode = 27`)** | `a61c99c6` (tag `v2.7.2.4`) | Kotlin/Android (`minSdk 28`, `targetSdk 34`, `online` + `offline` flavor) — `SliDeeN/MG4Control` fork'u | GitHub Actions (`release.yml`, AOSP platform imzası v1+v2+v3) → fork-only OTA |

- **SideStore / AltStore Kaynak URL'i:** `https://raw.githubusercontent.com/sensoyg/mg_takip_ios/main/docs/source.json`
- **iOS Paket Kimlikleri:** `com.mgtakip.app` + `com.mgtakip.app.widget` (ücretsiz Apple ID'deki 3 App ID sınırına sığması için **toplam 2 App ID**)
- **iOS Sürüm Dosyaları:** `package.json` (`"version": "1.1.4"`), `ios/App/project.yml` (`MARKETING_VERSION: "1.1.4"`). CI build numarasını otomatik artırır.
- **MG4Control Sürüm Dosyası:** `MG4Control_modified/app/build.gradle.kts` (`versionCode = 27`, `versionName = "2.7.2.4"`).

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
- `server/app/db.py` — `Database` sınıfı, SQLite WAL modu, 9 tablo şeması, idempotent `_migrate_schema()`, kullanıcı/oturum/cihaz anahtarı/araç/yedek yönetimi
- `server/app/security.py` — şifre hashleme, AES-256-GCM kimlik şifreleme, SHA-256 token/anahtar hashleme, cihaz anahtarı üretimi
- `server/app/saic/regions.py` — SAIC API bölge uç noktaları (`TR` dâhil)
- `server/app/saic/crypto.py` — SAIC API istek/cevap kripto katmanı
- `server/app/saic/client.py` — `list_vehicles()`, `parse_vehicle_capabilities()`, `get_charging_settings()`, `execute_command()` ve telemetri çekimi
- `server/app/saic/telemetry.py` — SAIC ham verisini güvenli sentinel kurallarıyla çözümleme
- `server/app/telemetry.py` — MG4Control 1 Hz batch/history alımı, `samples` 1 dk kovaları, AC şarj birleştirme, `READY` sürüş sürekliliği, çakışma tekilleştirme, `reconcile_fragmented_sessions()`
- `server/app/cost.py` — AC/DC tarife ve son 10 şarjın ağırlıklı ortalaması ile dinamik maliyet (`TL/kWh`)
- `server/app/poller.py` — 12V dostu adaptif SAIC sorgulayıcı, `dataPaused`, `nextPollAt`, kademeli komut sonrası doğrulama sorguları `(6s, 15s, 26s)`, günlük otomatik yedek
- `server/app/main.py` — FastAPI uygulaması, kimlik doğrulama, tüm REST uç noktaları ve başlangıçta `reconcile_fragmented_sessions()` çağrısı
- `server/app/web/{index.html,app.js,styles.css}` — OLED monokrom web paneli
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
| `MGT_POLL_IDLE_MIN` | `20` | Park hâlinde iSmart sorgu aralığı (dk, min 5) |
| `MGT_POLL_NIGHT_MIN` | `60` | Gece (`00:00–07:00`) iSmart sorgu aralığı (dk, min 15) |
| `MGT_MG4CONTROL_ACTIVE_WINDOW_MIN` | `5` | MG4Control canlı penceresi (bu süre içinde 1 Hz veri geldiyse iSmart sorgusu atlanır) |
| `MGT_MIN_TRIP_DISTANCE_KM` | `0.3` | Liste/özet/raporda gizlenecek kısa sürüş eşiği (`0.0–50.0` km) |
| `MGT_BACKUP_RETAIN` | `7` | Saklanacak en yeni gzip SQLite yedek sayısı |
| `MGT_DISABLE_BACKGROUND` | `0` | `1` ise arka plan polling ve yedek döngüleri kapanır |
| `MGT_DUCKDNS_SUBDOMAIN` / `MGT_DUCKDNS_TOKEN` | `""` | Yalnızca `--profile duckdns` kullanılırsa |

### SQLite Şeması (`server/app/db.py` — 9 Tablo, WAL Modu)
1. `users` (`id`, `email`, `password_hash`, `is_admin`, `created_at`)
2. `sessions` (`token_hash`, `user_id`, `name`, `created_at`, `last_used_at`)
3. `device_keys` (`id`, `label`, `key_prefix`, `key_hash`, `vin`, `created_at`, `last_used_at`, `revoked`) — yalnızca `/api/ingest/mg4control/*` yazma yetkisi
4. `kv` (`key`, `value`) — ayarlar (`settings`, `dataPaused`, `savedPlaces`, şifreli iSmart bilgileri vb.)
5. `vehicles` (`vin`, `name`, `brand`, `model`, `model_year`, `colour`, `series`, `battery_capacity_kwh`, `capabilities_json`, `active`)
6. `samples` (`vin`, `ts`, `source`, `json`, PK `(vin, ts)`) — 1 dakikalık zenginleştirilmiş özet kovalar
7. `trips` (`id`, `vin`, `source`, `start_ts`, `end_ts`, `distance_km`, `duration_s`, `start_soc`, `end_soc`, `consumed_kwh`, `regen_kwh`, `net_kwh`, `avg_kwh_per_100km`, `max_speed_kmh`, `avg_speed_kmh`, `ascent_m`, `descent_m`, `start_lat`, `start_lon`, `end_lat`, `end_lon`, `cost_try`, `unit_price_try`, `cost_source`, `outside_temp_avg_c`, `batt_temp_avg_c`, `soh_pct`, `profile_name`, `point_count`, `updated_at`)
8. `charges` (`id`, `vin`, `source`, `start_ts`, `end_ts`, `is_dc`, `start_soc`, `end_soc`, `peak_kw`, `avg_kw`, `energy_kwh`, `duration_s`, `lat`, `lon`, `batt_temp_start_c`, `batt_temp_end_c`, `batt_temp_max_c`, `outside_temp_c`, `cost_try`, `unit_price_try`, `cost_override`, `currency`, `soh_pct`, `point_count`, `updated_at`)
9. `telemetry_1hz` (`vin`, `ts`, `trip_id`, `charge_id`, `lat`, `lon`, `heading`, `altitude_m`, `speed_kmh`, `power_kw`, `soc`, `range_km`, `odometer_km`, `voltage_v`, `current_a`, `batt_temp_c`, `outside_temp_c`, `inside_temp_c`, `consumed_kwh`, `regen_kwh`, `soh_pct`, `tyre_{fl,fr,rl,rr}_bar`, `tyre_{fl,fr,rl,rr}_temp_c`, `charging`, `is_dc`, `drive_mode`, `regen_level`, `hvac_setpoint_c`, `ready`, `ready_session_id`, PK `(vin, ts)`)
   - İndeksler: `idx_samples_ts`, `idx_trips_vin_start`, `idx_charges_vin_start`, `idx_t1hz_trip`, `idx_t1hz_charge`, `idx_t1hz_ready_session`
   - `_migrate_schema()` her açılışta idempotent olarak `vehicles.capabilities_json`, `telemetry_1hz.ready`, `telemetry_1hz.ready_session_id` sütunlarını ve indeksini ekler.

### HTTP API Uç Noktaları (`server/app/main.py`)
- **Sağlık:** `GET /healthz`
- **Mobil & Oturum:** `POST /api/mobile/login`, `POST /api/mobile/register`, `POST /api/v1/logout`, `GET /api/mobile/sync` (`hasMore`, `latest1hz`, `settings`, `poller` döner), `POST /api/mobile/action` (eksik `targetSoc`/`currentLimitA` çiftini tamamlar, `not cfg.disable_background` ise `schedule_post_command_polls(6, 15, 26)` planlar, `verifyDelaysSec: [6, 15, 26]` döner; refresh aksiyonunda `sample` ve `poller` döner)
- **MG4Control Ingest (`X-Device-Key`):** `GET /api/ingest/mg4control/ping`, `POST /api/ingest/mg4control/batch`, `POST /api/ingest/mg4control/history`
- **Genel Bakış:** `GET /api/v1/overview` (araçlar, `latestSample`, `latest1hz`, `mg4controlLastSeenAt`, `mg4controlLive`, `poller`, `ismart`, `totals`, `storage`, `serverTime`)
- **Şarjlar:** `GET /api/v1/charges`, `GET /api/v1/charges/compare`, `GET /api/v1/charges/{charge_id}`, `PATCH /api/v1/charges/{charge_id}/cost`, `GET /api/v1/charges/{charge_id}/export`
- **Yolculuklar:** `GET /api/v1/trips`, `GET /api/v1/trips/{trip_id}`, `GET /api/v1/trips/{trip_id}/export`
- **Batarya & Rapor:** `GET /api/v1/health`
- **Ayarlar & Araçlar:** `GET /api/v1/settings`, `PUT/PATCH /api/v1/settings` (`minTripDistanceKm`, `dataPaused`, `savedPlaces`, tarifeler, polling aralıkları), `PATCH /api/v1/vehicles/{vin}` (görünen araç adı güncelleme)
- **SAIC iSmart & Cihaz Anahtarları:** `GET/POST/DELETE /api/v1/ismart`, `GET/POST /api/v1/device-keys`, `DELETE /api/v1/device-keys/{key_id}`
- **Yedekler:** `GET/POST /api/v1/backups`, `POST /api/v1/backups/run`, `GET /api/v1/backups/{filename}`

### Kritik Sunucu Algoritmaları ve Güvenlik Değişmezleri
1. **SAIC Sentinel Çözümleme ve `cached` Kapı Koruması:** Kapı/cam/bagaj/kaput durumlarında **yalnızca `== 1` açık, `== 0` kapalıdır**. `2`, `3`, `15`, `255`, `-128`, `-1` ve benzeri uyku/geçersiz kodlar `None` döner (asla `> 0` kullanılmaz). Kısmi uyku örnekleri sensör bazında önceki geçerli değeri `None` ile ezmez. `source == "cached"` iken `decode_sample()` açıkça `0` (kapalı) gelen gövde alanlarını (`doorsOpen`, `doorsOpenMask`, `windowsOpen`, `windowsOpenMask`, `bonnetOpen`, `bootOpen`, `sunroofOpen`) korur; açık/sıfır dışı bayraklar ve `handbrake` `None` olarak maskelenir. Ek olarak `server/app/main.py` içindeki `_resolve_locked_cached_doors()`, `/api/v1/overview` ve `/api/mobile/sync` yanıtlarında `source == "cached"` + `locked == 1` + `doorsOpen is None` durumunda sığ kopya üzerinde `doorsOpen: 0, doorsOpenMask: 0` döndürerek eski açık kapı durumunun kilitli araca yapışmasını engeller (`d3135df`).
2. **Donanım Yeteneği Otomatik Algılama:** `parse_vehicle_capabilities()` `vehicleModelConfiguration` verisini okuyup `vehicles.capabilities_json` içine kaydeder. Poller eski kayıtlar için tek seferlik `client.list_vehicles()` backfill yapar (`hasattr` korumalı).
3. **Şarj Akımı / Hedef SoC Koruma:** `charge_current` komutu gönderilirken mevcut `targetSoc` ve `currentLimitA` çifti korunur; eksikse `get_charging_settings()` ile geri okuma yapılır (`onBdChrgTrgtSOCReq: 0` gönderilmez).
4. **AC Şarj Oturum Birleştirme:** `AC_CHARGE_SLEEP_GAP_MS = 120 dk`. `dt_h <= 2.1` kontrolü ve enerji `0` görünürse ΔSoC yedeği kullanılır. Sunucu açılışında idempotent `reconcile_fragmented_sessions()` çalışır ve **`{"mergedCharges": int, "mergedTrips": int}`** döndürür.
5. **READY Süresince Sürüş Sürekliliği & History Tekilleştirme:**
   - `MG4Control` `v2.7.2.2+` için `ready` / `ready_session_id` bazlı oturum bütünlüğü korunur (`ready=0` çıkış işaretçisine kadar sürüş bölünmez).
   - Eski APK'lar için 1 Hz boşluk sürekliliği uygulanır.
   - Tarihsel `trips` içe aktarımı (`history`), aynı zaman aralığındaki `mg4control` 1 Hz sürüşlerini ezmez (**aynı batch içinde yeni açılan sürüşleri korumak için `str(existing["id"]) in touched_trips or int(existing["point_count"] or 0) > 0` kontrolü zorunludur**).
6. **Zengin 1 dk `samples` Kovaları:** MG4Control'den gelen `soc`, `range`, `odometer`, `power`, `voltage`, `current`, `battTemp`, `soh`, `tyre*`, `outsideTemp`, `insideTemp`, `heading`, `driveMode`, `regenLevel` alanları `samples` tablosuna yazılarak iOS'ta anında görünür hâle gelir.
7. **Adaptif Poller & Komut Doğrulama:** `dataPaused` durumunda polling durur (`nextPollAt = None`). Komut sonrası `(6s, 15s, 26s)` aralıklarında kademeli durum sorgusu planlanır; `stop()` çağrıldığında bekleyen görevler temizlenir.
8. **AAOS VHAL Lastik Önyükleme Varsayılanı Filtresi (`94a9c96` → `d3135df`):** Park/uyku uyanışında (`speed_kmh < 2.0`) 4 lastik sıcaklığı birden `30.0 °C` (±0.1) ve her basınç alanı `None` veya `2.20 bar` (±0.01) geldiğinde (ör. kısmi başlatılmamış `[None, 2.2, 2.2, 2.2]`) `_is_vhal_placeholder_tyres()` / `normalize_point()` tüm 8 lastik alanını `None` yapar; hareket hâlinde veya farklı basınçtaki gerçek `30 °C` okumalar korunur. Ayrıca açılışta idempotent `sanitize_vhal_placeholder_tyres(db)` aynı koşulla eski `telemetry_1hz` ve `samples` satırlarını temizler.

---

## 6. iOS Uygulaması & WidgetKit Mimarisi (`ios/App/`)

### Hedefler ve Giriş Akışı
- **Proje Üretimi:** `ios/App/project.yml` (XcodeGen; minimum iOS `17.0`, `SWIFT_VERSION: "5.0"`, `SWIFT_STRICT_CONCURRENCY: minimal`, `MARKETING_VERSION: "1.1.4"`).
- **Hedefler:** `App` (`com.mgtakip.app`) + gömülü `MgtWidgetExtension` (`com.mgtakip.app.widget`).
- **Giriş:** `ios/App/App/App.swift` (`MgtTakipApp`) → `@State private var store = MgtAppStore()`, `scenePhase == .active` iken `onAppBecameActive()`, `.background` iken `AppDelegate.scheduleNextRefresh()`, `mgtakip://` derin bağlantı yönlendirmesi.
- **Kök Görünüm:** `ios/App/App/Views/MgtRootView.swift` (`NavigationStack`, `MgtRoute` enum: `control`, `climate`, `charge`, `location`, `tripsHistory`, `drive`, `batteryReports`, `charts`, `schedule`, `settings`; üst bildirim bandı `MgtCommandStatusBanner` / `MgtToastBanner`; sheet'ler: `vehicleInfo`, `setup`, `privacy`, `legacyWeb`).

### Modül & Dosya Haritası
- **`ios/App/SharedCore/`** (hem `App` hem `MgtWidgetExtension` içinde derlenir):
  - `CarTheme.swift` — OLED monokrom tema token'ları ve Liquid Glass yardımcıları
  - `MgtSharedStore.swift` — `embedded.mobileprovision` üzerinden aktif App Group kimliğini otomatik çözer (SideStore/AltStore Team ID uyumlu); widget snapshot, özel araç adı/görseli, senkron kuyruğu, bildirim tekilleştirme ve `CryptoKit.AES.GCM` şifreli `BackgroundSessionConfig`
  - `MgtServerModels.swift` — Sunucu DTO'ları (`MgtServerOverview`, `MgtVehicleCapabilities`, `MgtServerSavedPlace`, `MgtServerPollerStatus`, `MgtServerIsmartSummary`, `MgtServerLatestSample`, `MgtServerLatest1Hz`, `MgtServerSettings`, `MgtServerSettingsPatch` vb.)
  - `MgtServerClient.swift` — `fetchOverviewQuick(vin:timeoutSeconds:)`, `requestServerPoll(vin:)`, `updateVehicleName(vin:name:)`, `/api/mobile/*`, `/api/v1/*`
  - `MgtSaicCrypto.swift` — `src/core/saic/crypto.ts` birebir Swift portu (CI'da `ios/Scripts/verify_saic_crypto.swift` + `tests/saic-crypto-vectors.json` ile doğrulanır)
  - `MgtSaicClient.swift` — `async/await` yerel SAIC istemcisi, `capabilities` çözümü, `getChargingSettings(vin:)`, `executeCommand(..., knownTargetSoc:, knownCurrentLimitA:)`; `source == "cached"` iken sunucudaki gibi açıkça `0` (kapalı) gelen gövde bayraklarını koruyup sıfır dışı/açık bayrakları ve `handbrake` alanını `nil` yapar (`d3135df`)
  - `MgtChargingAttributes.swift` — ActivityKit Live Activity modeli/yöneticisi
  - `MgtBackgroundCommandRunner.swift` — Widget butonları, Live Activity, ControlWidget, AppIntents ve `BGAppRefreshTask` için ortak motor; sunucu modunda `refreshTelemetry()` önce `fetchOverviewQuick` kullanır (`isDc` önceliği düzeltilmiş)
- **`ios/App/App/Services/`:**
  - `MgtAppStore.swift` — Merkezi `@Observable` durum yöneticisi (`currentSample` 4 katmanlı birleştirme, sayfalı `syncServer()` — `hasMore` için en fazla 4 sayfa, yerel→sunucu geçişinde önbellek temizleme, `clearLocalCache()` ile bellek içi `serverOverview`/`serverHealth`/`serverTrips`/`serverCharges`/`lastServerSyncAttemptMs` sıfırlama ve sunucu modunda `refreshNow(force: true)` tetikleme, `applyServerSettings()`, `pushSavedPlacesToServerIfNeeded()`, `setServerDataPaused()`, `setVehicleDisplayName()`, `refreshServerData(months:notifyOnError:)`, aşamalı komut doğrulama)
  - `MgtModels.swift` — `MgtVehicle` (`isMg4Series`, `hasSunroof`, `supportsRemoteWindows`, `hasEpb`), `MgtSample` (MG4Control alanları `heading` sonrasına ekli), `coalesced(with:)` (`out.doorsOpen == nil && out.locked == 1 && prev.locked != 1 && (prev.doorsOpen ?? 0) > 0` durumunda eski açık kapıyı taşımak yerine `0` ayarlar) / `hasAllCoalescedFields`, `resolvedHandbrakeEngaged(for:)`
  - `MgtLocalDatabase.swift` — Yerel SQLite katmanı (`MgtDatabase.swift` değil!)
  - `MgtKeychain.swift` — Keychain yardımcıları
  - `MgtGeocodeCache.swift` — Ters konum (adres) önbelleği
  - `CarHaptics.swift` — UIKit dokunsal geri bildirim
- **`ios/App/App/Views/`:** `AuthViews.swift`, `MgtRootView.swift`, `HomeView.swift` (4 katman + `VehicleInfoSheet`), `ControlView.swift` (yetenek korumalı cam/sunroof, EPB, lastik basınç + `°C`), `ClimateView.swift` (ön koltuk + direksiyon ısıtma, arka koltuk ısıtma yok), `ChargingView.swift`, `ChargeDetailView.swift`, `LocationView.swift`, `TripsHistoryView.swift` (`DayTimelineView` sürüş/şarj maliyet ayrımı), `TripDetailView.swift`, `DriveHistoryView.swift`, `BatteryReportsView.swift` (Lastikler kartı kaldırıldı, aylık sürüş vs şarj maliyeti ayrıldı), `ChartsView.swift` (`battTempC`, `sohPct`, `tyre*TempC`, sunroof yetenek koruması, EPB `"Çekili"`/`"Bırakılı"`), `ScheduleView.swift`, `SettingsView.swift` (inline `serverError` bandı, ayrıştırılmış `tripDistanceSection` + `serverStatusRows`, `ismartStatusLabel`, `serverPollerLabel`, sunucu modunda yerel-only istatistikler gizli).
- **`ios/App/App/` kök yardımcı:** `AppDelegate.swift`, `SceneDelegate.swift`, `CapacitorView.swift`, `MgtBridgeViewController.swift`, `MgtMapSheetView.swift` (Tesla tarzı araç yön oku), `AppIntents/MgtAppIntents.swift` (Siri/Kestirmeler Türkçe intent'ler).
- **`ios/App/MgtWidgetExtension/`:**
  - `MgtVehicleWidget.swift` — `systemSmall`, `systemMedium` (4×2 büyütülmüş MG4 silueti), `systemLarge`, `accessoryCircular` (`.gaugeStyle(.accessoryCircularCapacity)`), `accessoryRectangular`, `accessoryInline` (tüm kilit ekranı ailelerinde `AccessoryWidgetBackground()`). Sunucu modunda `getTimeline()` doğrudan `fetchOverviewQuick` (8 sn) çağırıp `latestSample` + `latest1hz` birleştirir, `MgtSharedStore` kaydeder, Live Activity'yi eşitler, şarjdayken **5 dk**, boştayken **15 dk** sonra yenileme ister.
  - `MgtChargingLiveActivity.swift` — Kilit ekranı şarj kartı + Dynamic Island
  - `MgtControlWidgets.swift` — `@available(iOS 18.0, *)` Denetim Merkezi (Kilitle, Klima, Şarj)
  - `MgtWidgetIntents.swift`, `MgtWidgetBundle.swift`
- **`ios/App/App/Plugins/` (9 Capacitor Eklentisi — yedek `legacyWeb` sheet için):** `MgtBackgroundPlugin`, `MgtExternalPlugin`, `MgtHapticsPlugin`, `MgtLocalDbPlugin`, `MgtLocationPlugin`, `MgtNotificationsPlugin`, `MgtSecureStorePlugin`, `MgtVoicePlugin`, `MgtWidgetPlugin`.
- **Yedek Web Katmanı:** `src/`, `shared/`, `capacitor.config.ts`, `vite.config.ts`, `index.html`. (React 19 + Vite + TypeScript; ana uygulama artık native SwiftUI'dır, eski web arayüzü Ayarlar → Gelişmiş altındaki `legacyWeb` sheet'inden açılır.)

### Önemli iOS Davranış Ayrıntıları
- **`currentSample` 4 Katmanlı Birleştirme:** `currentSamples` + `serverOverview.latestSample` + `serverOverview.latest1hz` + `serverHealth.tyres`/`latestSohPct`.
- **Komut Gönderimi:** Gerçek (demo olmayan) modda sahte iyimser durum (fake optimistic toggle) **yoktur**. Kademeli doğrulama gecikmeleri:
  - Sunucu modu: `[(7, false), (9, false), (12, true), (17, true)]` (`(saniye, forcePoll)`)
  - Yerel mod: `[(8, false), (14, false), (22, false)]`
- **Opsiyonel Alanlar:** `MgtServerOverview.poller` (`MgtServerPollerStatus?`) ve `MgtServerOverview.ismart` (`MgtServerIsmartSummary?`) opsiyoneldir; her kullanımda güvenli unwrap zorunludur. `MgtServerStorage.dbSizeBytes` doğrudan `Int64`'tür.

---

## 7. Araç İçi `MG4Control_modified` Fork'u (`sensoyg/MG4Control_modified`)

- **Temel:** `SliDeeN/MG4Control` fork'u, `applicationId = "com.mg4.control"`, `minSdk = 28` (AAOS 9), `targetSdk = 34`, flavor'lar: `online` ve `offline`.
- **Güncel Sürüm:** `v2.7.2.4` (`versionCode = 27`, commit `a61c99c6`).
- **`cloudsync/` Paketi (`app/src/main/java/com/mg4/control/cloudsync/`):**
  - `CloudSyncConfig.kt` — Sunucu URL'i, `X-Device-Key` (yalnızca yazma yetkili), VIN, gönderim aralığı (`15s` / `30s` / `60s`)
  - `CloudSyncPayload.kt` — Telemetri noktası serileştirme; **`ready: Int? = null`** ve **`readySessionId: String? = null`** alanları `hasUsefulData` kontrolüne dâhildir; **`isVhalBootPlaceholderTyres()`**, `validTyreBar()` ve `validTyreTempC()` yardımcıları park/uyku uyanışında 4 sıcaklık birden `30 °C` ve basınçlar `null`, aralık dışı (`!in 50..600`) veya `220 kPa` geldiğinde önyükleme varsayılanını filtreler (`a61c99c6`)
  - `CloudSyncQueue.kt` — Çevrimdışı dayanıklı SQLite kuyruğu (araç tünelde/internetsizken veri kaybolmaz)
  - `CloudSyncTransport.kt` — gzip sıkıştırmalı `POST /api/ingest/mg4control/{batch,history}` ve `GET /ping`
  - `CloudSyncManager.kt` — `currentReadySessionId` yaşam döngüsü: `READY` girişinde benzersiz oturum kimliği açar, çıkışta kapanan `ready=1` noktası + `ready=0` sınır işaretçisi gönderir, `lastSampleTsMs` monotonik artar
  - `CloudSyncDialog.kt` — Araç içi bulut eşitleme ayar penceresi (`Test Et`, `Dosyadan Al`, `Şablon Yaz`)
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
- **2. Adım — VM İçinde Güncelleme (SELinux etiketi dâhil):**
  ```bash
  cd ~/mg_takip_ios && git pull origin main && cd server && sudo chcon -Rt container_file_t data Caddyfile && docker compose up -d --build
  ```
- **Alternatif — PowerShell Tek Komutla Güncelleme:**
  ```powershell
  ssh -o ServerAliveInterval=30 -i "$env:USERPROFILE\Downloads\mg.key" opc@<SUNUCU_IP> "cd ~/mg_takip_ios && git pull origin main && cd server && sudo chcon -Rt container_file_t data Caddyfile && docker compose up -d --build"
  ```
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
- **`.github/workflows/tests.yml`:** JVM birim testleri (`Unit tests (JVM)`).
- **`.github/workflows/security.yml`:** Güvenlik taraması.
- **`.github/workflows/release.yml`:** `v*` tag push → platform imzalı `MG4Control-online-<ver>.apk` + `MG4Control-secure-<ver>-offline.apk` → imza şeması doğrulaması (`v1/v2/v3` + exact `c8a2e9bccf...` digest) → GitHub Release yayını → araç içi OTA.

---

## 10. Doğrulama Komutları

Her kod değişikliğinden sonra çalıştırın:

```bash
# 1. Sunucu testleri (son doğrulama: 61 passed)
pytest server/tests -v

# 2. Web / TS tip ve birim testleri (son doğrulama: 5 dosya, 15 passed)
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
# ./gradlew :app:testOnlineDebugUnitTest --no-daemon
# (Kısıtlı sandbox'larda Robolectric Maven Central HTTP 429 verebilir; CI Tests + Release mutlaka yeşil olmalı)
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
10. **Gradle flavor belirsizliği:** `MG4Control_modified` içinde `testDebugUnitTest` değil `:app:testOnlineDebugUnitTest` çalıştırın.
11. **Docs commit'lerinde `[skip ci]`:** Unutulursa gereksiz 7 dk macOS derlemesi tetiklenir.
12. **Eski `ARCHITECTURE.md`:** Capacitor/hibrit mimarisini anlatır; güncel SwiftUI + FastAPI + MG4Control mimarisi için daima `AI_HANDOFF.md` kullanın.
13. **SQLite `SCHEMA_SQL` içinde sonradan eklenen sütunlara indeks:** `Database.__init__()` önce `SCHEMA_SQL`, sonra `_migrate_schema()` çalıştırır. Mevcut üretim veritabanında henüz bulunmayan sütunlara (ör. `telemetry_1hz.ready_session_id`) `SCHEMA_SQL` içinde `CREATE INDEX` yazılırsa açılışta `OperationalError: no such column` hatası oluşur ve konteyner `unhealthy` kalır. Bu indeksler daima `_migrate_schema()` içinde `ALTER TABLE` sonrasında oluşturulmalıdır (`15a5da4` düzeltmesi).
14. **MG4 AAOS VHAL sahte lastik varsayılanı (`2.20 bar` veya kısmi `None/0` + `30 °C`):** Araç park/uyku uyanışında TPMS CAN çerçeveleri gelmeden önce 4 lastiğe birden `30 °C` ve basınçlara `220 kPa` (`2.20 bar`, float32 `2.200000047683716`) veya başlatılmamış `None`/`0` (ör. `[None, 2.2, 2.2, 2.2]`) döndürebilir. İlk filtre (`94a9c96`) 4 basıncın da dolu olmasını şart koştuğundan kısmi `None` satırları kaçmıştı. `d3135df` ve `MG4Control_modified v2.7.2.4` (`a61c99c6`) ile yalnızca `speed_kmh < 2.0` ve 4 sıcaklığın tamamı `30 °C` iken her basınç `None`/`0`/`!in 50..600` veya `2.20 bar` olduğunda filtrelenir ve açılışta temizlenir.
15. **`source == "cached"` maskelemesinin eski açık kapıyı yapıştırması & `clearLocalCache()`:** Eski `decode_sample()` tüm gövde bayraklarını `source == "cached"` iken `None` yaptığından `MgtSample.coalesceLastValid()` kilitli (`locked == 1`) araçta eski bir canlı çıkış örneğine gidip `"Sol ön kapı açık"` durumunu kalıcı olarak yapıştırıyordu. `d3135df` (`v1.1.4`) hem sunucu/iOS'ta açıkça `0` (kapalı) gelen bayrakları koruyarak hem `_resolve_locked_cached_doors()` / `MgtSample.coalesced(with:)` kilitli-kapı korumasıyla bu sorunu çözer. Ayrıca `clearLocalCache()` artık bellek içi `serverOverview`/`serverHealth`/`serverTrips`/`serverCharges` durumlarını da temizleyip sunucu modunda `refreshNow(force: true)` tetikler.

---

## 12. Sürüm ve Değişiklik Günlüğü (Kronolojik)

- **iOS `v1.0.x` (build 10 ve öncesi):** Capacitor hibrit başlangıç sürümü, SideStore/AltStore kurulumu, `gunConnected` tip düzeltmesi, `NSLocationWhenInUseUsageDescription` bildirimi.
- **Self-Hosted Sunucu (`2dc7dce`):** FastAPI + SQLite (WAL) + Caddy otomatik HTTPS + 1 Hz MG4Control ingest + adaptif iSmart poller + web paneli.
- **iOS `v1.1.0` (build 13, `0c1f0e6`, `7d1fb6c`):** Native SwiftUI geçişi, gerçek iOS 26 Liquid Glass (`macos-26-intel`), ABRP tarzı geçmiş/grafikler, self-hosted API bağlantısı, 6 donanım düzeltmesi.
- **Proje Kuralları (`3400e5e`):** `GEMINI.md` ve `.agents/skills/mg4-release-ops/SKILL.md` eklendi.
- **iOS `v1.1.1` (build 14, `e93aa52`):** Widget şeffaf siluetleri ve 4×2 boyut iyileştirmesi, doğrulama kuyruğu, 35+ grafik, adaptif polling ve hata düzeltmeleri.
- **MG4Control `v2.7.2.1` (`a980390a`):** `cloudsync` SQLite kuyruğu/gzip batch/UI + fork-only OTA yapılandırması + platform imzalı GitHub Release.
- **iOS `v1.1.2` (build 15, `ec608f4`):** Arka koltuk ısıtma arayüzü kaldırıldı, haritaya Tesla tarzı araç yön oku eklendi.
- **iOS `v1.1.3` (build 17, `d24f340` → `511eac9` → `11aeb98`) + MG4Control `v2.7.2.2` (`versionCode = 25`, `eb3169c4`):** 12 maddelik toplu düzeltme ve iyileştirme:
  - (1) MG4 uzaktan cam butonları gizlendi (sensör korundu)
  - (2) `charge_current` içinde `targetSoc`/`currentLimitA` çifti korundu
  - (3) `vehicleModelConfiguration` ile otomatik sunroof yetenek algılama
  - (4) AC şarj oturum birleştirme (`120 dk` uyku boşluğu, ΔSoC yedeği, açılış reconciliation)
  - (5) Widget `getTimeline()` doğrudan `GET /api/v1/overview` (8 sn) çağırarak arka planda yenileme
  - (6) Sunucu kademeli komut doğrulama `(6s, 15s, 26s)` + sahte iyimser durumun kaldırılması
  - (7) Sunucu tek doğruluk kaynağı (ayarlar, `minTripDistanceKm`, `dataPaused`, `savedPlaces`, araç adı PATCH, `nextPollAt`, `hasMore` sayfalama, yerel→sunucu önbellek temizliği)
  - (8) Zengin 1 dk `samples` kovası + `currentSample` 4 katmanlı birleştirme + `serverError` göstergesi
  - (A) Günlük ve aylık raporlarda sürüş vs şarj maliyeti ayrımı
  - (B) `MG4Control` `v2.7.2.2` `ready`/`readySessionId` ile READY boyunca sürüş bölünmemesi
  - (C) EPB el freni `"Çekili"` / `"Bırakılı"` mantığı (`resolvedHandbrakeEngaged(for:)`)
  - (D) Batarya/Raporlar'dan Lastikler kartı kaldırıldı, Kontrol ekranında lastik basınçlarının yanına `°C` sıcaklık eklendi
  - CI doğrulama: `Server Checks` (`53040712367`), `Build MG Takip iOS IPA` (`53041954948`), `MG4Control` `Security` (`53041280777`), `Release v2.7.2.2` (`53041283302`), `Tests` (`53041280793`) tümü başarılı.
- **2026-12-31 (Doküman, `59448b3`, `[skip ci]`):** Çoklu yapay zeka devir teslim el kitabı `AI_HANDOFF.md` ve otomatik giriş dosyaları (`AGENTS.md`, `CLAUDE.md`, `GEMINI.md` §5) eklendi.
- **2026-12-31 (Sunucu Düzeltme, `15a5da4`):** Eski üretim SQLite veritabanlarında `idx_t1hz_ready_session` indeksinin `ALTER TABLE` öncesinde oluşturulmaya çalışılması kaynaklı `unhealthy` açılış hatası giderildi; regresyon testi `test_startup_migrates_legacy_db_without_new_columns` eklendi (`pytest server/tests -v`: 59 passed, CI `Server Checks` `53044561138` başarılı).
- **2027-01-01 (Sunucu `94a9c96` + MG4Control `v2.7.2.3` / `versionCode = 26`, `c8ab7517`):** Park/uyku uyanışında AAOS VHAL'in 4 lastiğe birden yazdığı sahte `(2.20 bar / 30 °C)` önyükleme varsayılanı hem sunucuda (`normalize_point` filtresi + açılışta idempotent `sanitize_vhal_placeholder_tyres`) hem `MG4Control` kaynak tarafında (`isVhalBootPlaceholderTyres`, `validTyreBar`, `validTyreTempC`) filtrelendi. Doğrulama: `pytest server/tests -v` **60 passed**, `Server Checks` (`53105717376`), `MG4Control` `Security` (`53105826463`), `Release v2.7.2.3` (`53105828993`) ve `Tests` (`53105826477`) başarılı.
- **2027-01-01 (Sunucu + iOS `v1.1.4` build 18, `d3135df` → `docs/source.json`: `5176fdd` + MG4Control `v2.7.2.4` / `versionCode = 27`, `a61c99c6`):** Canlı DB incelemesinde tespit edilen iki sorun giderildi:
  - (1) Kısmi başlatılmamış `[None, 2.2, 2.2, 2.2]` / `0` basınç + `30 °C` AAOS VHAL önyükleme satırları hem sunucu (`_is_vhal_placeholder_tyres` + `sanitize_vhal_placeholder_tyres`) hem `MG4Control` (`isVhalBootPlaceholderTyres`) tarafında filtrelenip açılış temizliğine eklendi.
  - (2) `source == "cached"` iken `locked == 1` ve `doorsOpen == None` durumunun eski canlı `"Sol ön kapı açık"` değerini yapıştırması sunucuda (`decode_sample` + `_resolve_locked_cached_doors` → `overview` ve `mobile/sync`) ve iOS'ta (`MgtSaicClient` + `MgtSample.coalesced(with:)`) düzeltildi; `MgtAppStore.clearLocalCache()` bellek içi sunucu önbelleğini sıfırlayıp yeniden yenileme yapacak şekilde güncellendi.
  - Doğrulama: `pytest server/tests -v` **61 passed**, `npm run typecheck && npm test` **15 passed**, araç PNG RGBA/alpha **4/4**, CI `Server Checks` (`53109772145`, 19s), `Build MG Takip iOS IPA` (`53109772206`, 9m25s), `MG4Control` `Security` (`53109868361`, 1m27s), `Release v2.7.2.4` (`53109870802`, 5m56s) ve `Tests` (`53109868374`, 11m45s) tümü başarılı.

---

## 13. Sonraki Adımlar / Açık Bekleyen İşler

1. **Saha Doğrulaması (Kullanıcı Kurulumu Sonrası):**
   - Oracle Cloud VM'de Bölüm 8'deki SSH + güncelleme komutunu çalıştırıp açılışta eski parçalı şarj/sürüş oturumlarının birleştiğini, kısmi `None/2.20 bar + 30 °C` VHAL satırlarının temizlendiğini ve kilitli araçta kapı durumunun doğru göründüğünü doğrulamak.
   - iPhone'da SideStore kaynağını yenileyip **v1.1.4 (build 18)** kurulumunu, önbellek temizleme/yenileme akışını ve widget arka plan güncellemesini test etmek.
   - Araçta **MG4Control `v2.7.2.4` (`versionCode = 27`)** OTA güncellemesini kurup `READY` oturum bütünlüğü ile lastik verilerini doğrulamak.
2. **İleri Dönem Fikir (Başlanmadı):**
   - BLE dijital anahtar (önce SAIC/MG4 BLE protokolü ve iOS arka plan kısıtları açısından fizibilite değerlendirmesi gerekir).
