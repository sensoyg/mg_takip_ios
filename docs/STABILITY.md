# MG Takip

## 1.1.5 · Sunucu ve iOS / MG4Control 2.7.2.5 (28)

- Sıralı telemetride session_rollups son noktadan devam eder. Geç gelen ve düzeltilen kayıtlarda oturum baştan hesaplanır. Mevcut veritabanının ilk açılışında ek indeks oluşturulur.
- Yeni MG4Control paketleri araç başına her dakika için tek özette birleşir. Aynı dakikadaki iSmart kayıtları bağımsızdır. Ham 1 Hz geçmişi korunur. Eski dakikalar toplu olarak silinmez.
- GET /api/v1/trips ve /api/v1/charges için nextCursor değerini cursor parametresiyle gönderin. Son sayfada nextCursor boş olur. Zamanı eşit kayıtlarda sıralama kimliği de kullanır.
- sensorTs alanı sensör bazında milisaniye tutar. Kaynak ölçüm zamanı vermiyorsa uygulama son gözlem zamanını kullanır. Zamanı bilinmeyen önbellek ve sağlık raporu değerlerini canlı saymayın.
- Dağıtım öncesi veritabanını yedekleyin. Önce sunucuyu güncelleyin. SideStore kaynağını yalnızca IPA yayımlandıktan sonra otomatik iş akışı günceller.

- Kullanıcı demo modunun kaldırılmasını istedi. SwiftUI, widget ve React girişleri ile örnek veri üreticileri kaldırıldı. Eski demo oturumları yeniden giriş gerektirir. Eski kayıtları tanımak için uyumluluk alanlarını koruyun.
- Widget komut kabulünü ölçüm olarak kaydetmez. Ana uygulama doğrulamada aynı VIN için komut sonrası ham live verisini kullanır. Klima açıkken hedef değiştiyse yeni setpoint ölçümü de gerekir. Bildirim ve widget yenileme zamanlarıyla ölçüm zamanını karıştırmayın.
- Sunucuda samples.revision ve benzersiz indeks açılışta eklenir. GET /api/mobile/sync?order=revision ile r: imleci kullanılır. İlk sayfa son ölçümleri getirir, sonraki sayfalar yazma sırasını izler. Eski istemcilerin zaman imleci korunur. Yükseltmeden önce veritabanı yedeği alın. Önce sunucu, sonra iOS güncellenmeli.
- Farklı READY kimlikleri ayrılır. MG4Control_modified 2604456 yüklemeyi ayrı HandlerThread üzerinde yürütür. Araç süreci READY sırasında yeniden başlatılırsa yeni kimlik üretilebileceği için sahada test edin.
- Şarj geçmişi mevcut 1 Hz özeti ve elle girilmiş tutarı ezmez. Yolculuk fiyatı başlangıç anına kadar tamamlanan son 10 geçerli şarja dayanır. Elle sıfır girilen şarj dahildir. Beş dakikayı aşan güç boşluklarında varsa SoC değişimi kullanılır, yoksa aralık hesaba katılmaz. Bu bir tahmindir. Önceden zarar görmüş kayıtlar otomatik geri yüklenmez.
- Yerel doğrulama 70 sunucu testi, npm typecheck ve 15 web testi başarılı. 4 PNG RGBA ve köşeler şeffaf. Swift ve Kotlin sözdizimi kontrol edildi. Xcode, Gradle, araç ve telefon doğrulaması bekliyor.
