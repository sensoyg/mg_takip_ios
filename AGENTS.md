# MG Takip — Yapay Zeka Ajanı Giriş Talimatları (`AGENTS.md`)

Bu depoya başka bir oturumdan veya farklı bir yapay zeka aracıyla (Codex, ChatGPT, Cursor, Copilot, Windsurf, Gemini vb.) devam ediyorsanız işlem yapmadan önce şu dosyaları okuyun:

1. **`AI_HANDOFF.md`** — Projenin eksiksiz teknik el kitabı, sürüm tablosu, sunucu/iOS/WidgetKit/`MG4Control_modified` mimarisi, veritabanı şeması, API uç noktaları, operasyon komutları, öğrenilmiş tuzaklar ve kronolojik değişiklik günlüğü.
2. **`GEMINI.md`** — Tasarım (OLED / iOS 26 Liquid Glass), şeffaf RGBA araç görseli, WidgetKit, SAIC sentinel telemetri güvenliği ve gizlilik kuralları.
3. **`.agents/skills/mg4-release-ops/SKILL.md`** — Oracle Linux 9 Always Free sunucu kurulum/güncelleme veya `MG4Control_modified` AAOS 9 platform imzalama/OTA işleri için operasyon rehberi.

## Zorunlu Çalışma Kuralları
- Her anlamlı ilerleyişte **`AI_HANDOFF.md`** dosyasını güncelleyin (yeni sürümler, şema/API değişiklikleri, düzeltilen hatalar ve sürüm günlüğü).
- Her iki depo (`sensoyg/mg_takip_ios` ve `sensoyg/MG4Control_modified`) **public** olduğundan hiçbir dosyaya gerçek VIN, kişisel e-posta, Public IP, parola, cihaz anahtarı veya token yazmayın.
- Oracle Cloud sunucusu için komut verirken her zaman Windows PowerShell SSH bağlantı komutunu (`ssh -o ServerAliveInterval=30 -i "$env:USERPROFILE\Downloads\mg.key" opc@<SUNUCU_IP>`) birlikte verin.
- Yalnızca doküman değişikliklerinde commit mesajına **`[skip ci]`** ekleyin.
- Değişiklikleri `pytest server/tests -v`, `npm run typecheck && npm test` ve araç PNG'leri için 32-bit RGBA / şeffaf köşe (`alpha == 0`) kontrolü ile doğrulayın.
- Kullanıcıyla Türkçe, kısa ve net iletişim kurun.
