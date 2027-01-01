# MG Takip

Kararlılık çalışması (yayınlanmadı)

- Kullanıcı demo modunun kaldırılmasını istedi. SwiftUI, widget ve React girişleri ile örnek veri üreticileri kaldırıldı. Eski demo oturumları yeniden giriş gerektirir. Eski kayıtları tanımak için uyumluluk alanlarını koruyun.
- Widget komut kabulünü ölçüm olarak kaydetmez. Ana uygulama doğrulamada aynı VIN için komut sonrası ham live verisini kullanır. Klima açıkken hedef değiştiyse yeni setpoint ölçümü de gerekir. Bildirim ve widget yenileme zamanlarıyla ölçüm zamanını karıştırmayın.
- Sunucuda samples.revision ve benzersiz indeks açılışta eklenir. GET /api/mobile/sync?order=revision ile r: imleci kullanılır. İlk sayfa son ölçümleri getirir, sonraki sayfalar yazma sırasını izler. Eski istemcilerin zaman imleci korunur. Yükseltmeden önce veritabanı yedeği alın. Önce sunucu, sonra iOS güncellenmeli.
- Farklı READY kimlikleri ayrılır. MG4Control_modified 86c3dae yüklemeyi ayrı HandlerThread üzerinde yürütür. Araç süreci READY sırasında yeniden başlatılırsa yeni kimlik üretilebileceği için sahada test edin.
- Şarj geçmişi mevcut 1 Hz özeti ve elle girilmiş tutarı ezmez. Yolculuk fiyatı başlangıç anına kadar tamamlanan son 10 geçerli şarja dayanır. Elle sıfır girilen şarj dahildir. Beş dakikayı aşan güç boşluklarında varsa SoC değişimi kullanılır, yoksa aralık hesaba katılmaz. Bu bir tahmindir. Önceden zarar görmüş kayıtlar otomatik geri yüklenmez.
- Yerel doğrulama 67 sunucu testi, npm typecheck ve 15 web testi başarılı. 4 PNG RGBA ve köşeler şeffaf. Swift ve Kotlin sözdizimi kontrol edildi. Xcode, Gradle, araç ve telefon doğrulaması bekliyor.
