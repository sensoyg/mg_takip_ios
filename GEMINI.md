---
description: MG Takip iOS, WidgetKit, SAIC telemetri ve self-hosted sunucu koruma kuralları
---

# MG Takip — Proje Kuralları

## 1. Tasarım ve Asset Standartları (Tesla / Rivian Minimalist OLED)
- Zemin `#000000`, ikincil yüzey `#161618` (`CarTheme`); neon renk, renkli gradyan ve glow kullanılmaz.
- Renk yalnızca donanım durumu veya grafik serisi ayrımı içindir (`charging` `#30D158`, `heating` `#FF6B2C`, `cooling` `#5AC8FA`, `warning` `#FF453A`).
- Tipografi yalnızca SF Pro; değişen tüm sayılarda `.monospacedDigit()` kullanılır.
- **Ana ekran menü satırları ve iOS 26 Liquid Glass:** Her öğe ayrı, göz yormayan hafif Liquid Glass kartı olmalıdır (`#available(iOS 26, *)` altında gerçek `.glassEffect` + `GlassEffectContainer`; `#if compiler`, `UIDesignRequiresCompatibility` veya buzlu cam ikamesi kullanılmaz; yalnızca iOS 17–18 için temiz `CarTheme.surface` fallback bırakılır). CI derlemeleri `Xcode 26.x` / `iOS 26 SDK` sağlayan `macos-26-intel` runner'ında çalıştırılır (`macos-26` arm64 kuyruk zaman aşımından kaçınmak için).
- **Şeffaf araç görselleri:** App ve `MgtWidgetExtension` içindeki tüm araç PNG'leri (`mg4_hero`, `mg4_control`, `mg4_climate`) **32-bit `RGBA`** ve köşeleri tam şeffaf (`alpha == 0`) olmalıdır; opak siyah `RGB` görsel eklenmez.

## 2. WidgetKit & Lock Screen Kuralları
- `.accessoryCircular`, `.accessoryRectangular` ve `.accessoryInline` ailelerinde opak siyah `CarTheme.background` yerine `AccessoryWidgetBackground()` / titreşimli (vibrant) kilit ekranı arka planı kullanılır.
- Yuvarlak batarya göstergesi `.gaugeStyle(.accessoryCircularCapacity)` ile kurulur.
- Düzenlenebilir araç adı App Group (`MgtSharedStore`) üzerinden ana uygulama, widget ve Live Activity arasında paylaşılır.

## 3. SAIC iSmart Telemetri Güvenliği
- Kapı, cam, bagaj ve kaput durumlarında yalnızca `== 1` açık, `== 0` kapalı kabul edilir. `2`, `3`, `15`, `255`, `-128`, `-1` ve benzeri uyku/geçersiz kodlar `nil`/`None` olarak çözümlenmelidir (asla `> 0` kullanılmaz).
- Yeni gelen kısmi/uyku örnekleri `nil` alanlarla önceki geçerli durumu ezmemelidir; sensör bazında son geçerli değer korunur.
- Uzaktan direksiyon ısıtma (`steering_wheel_heat`) ve koltuk ısıtma kontrolleri `mg4_climate` görseli üzerinde oransal olarak doğrudan ilgili donanıma hizalanır.

## 4. Yolculuk Filtreleme & Doğrulama
- `minTripDistanceKm` varsayılanı `0.3 km`'dir (`0.0–50.0` aralığı); hem sunucu (`GET/PATCH /api/v1/settings`, `/api/v1/trips`, özet/rapor toplamları) hem iOS yerel modu bu eşikle tutarlı çalışmalıdır.
- Her değişiklikte `pytest server/tests -v`, `npm run typecheck && npm test` ve araç görselleri için RGBA/alpha kontrolü doğrulanır.
