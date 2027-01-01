# MG Takip

## 1.2.1 · Sunucu ve iOS (21) / MG4Control 2.7.3.1 (30)

- AC şarj detayında SoC ve zaman görünümleri ayrıldı. SoC gruplarında aktif gücün medyanı kullanılıyor. iOS grafiklerinde aynı zaman damgasındaki örnekler birleştiriliyor ve çizgiler grafik alanıyla sınırlanıyor.
- Sunucuda LTTB örnekleme sınırları düzeltildi. Araç ünitesi uyurken oluşan şarj boşlukları, 120 saniyelik yakınlık eşiğiyle uygun iSmart kayıtlarından tamamlanıyor.
- `0x2160f43c` AC giriş akımıdır. MG4Control artık bu değeri batarya sıcaklığı olarak göndermiyor. Sunucu eski sürümlerin (≤ 2.7.3.0) hatalı alanını HTTP ve WebSocket üzerinden süzüyor. İlk açılışta sunucu ve iOS hatalı geçmiş değerleri temizliyor. Eksik sıcaklık arayüzde gizleniyor.
- Önce [yedekli sunucu güncellemesini](../AI_HANDOFF.md#8-oracle-cloud-sunucu-operasyon-rehberi) uygulayın. Ardından SideStore ve araç OTA güncellemelerini kontrol edin.

### Açık gözlem · Widget ve şarj canlı etkinliği

Uygulamayı açmadan değerlerin eski kaldığı bildirildi. WidgetKit şarjda 5, diğer durumlarda 15 dakika sonrasını talep ediyor. Oturuma erişemezse veya 8 saniye zaman aşımlı istek başarısız olursa önceki kayıt kalıyor. Arka plan görevi en erken 15 dakika sonrasına planlanıyor. iOS çalışma zamanını belirliyor. Canlı etkinlik `pushType: nil` ile başlıyor. 30 dakikalık `staleDate` yeni veri çekmiyor.

Cihazda sunucu ölçüm zamanını, son başarılı arka plan yenilemesini ve kart değerlerini karşılaştırın. Paylaşılan oturum erişimi ve ağ hatalarını kişisel veri kaydetmeden kontrol edin. Kesin neden henüz doğrulanmadı.

## 1.2.0 · Sunucu ve iOS / MG4Control 2.7.3.0 (29)

- İsteğe bağlı (izleyici odaklı) 1 Hz canlı akış eklendi: araç `WS /api/ingest/mg4control/ws` (`X-Device-Key`, yalnızca `online` flavor'da `okhttp:4.12.0`), iOS/web ise `WS /api/v1/live/ws` (Bearer token) üzerinden bağlanır. En az 1 izleyici varken araç saniyede bir bellek içi `live_hub`'a canlı `live_frame` gönderir (SQLite saniyede bir yazılmaz); izleyici yokken mevcut SQLite kuyruğu ve 15–30 sn HTTP toplu yükleme sürer.
- `MG4Control` canlı bağlıyken sunucu iSmart poller'ını atlar ve 61 alanlık tam VHAL durumunu (klima, ısıtma, şarj hedefi/AC akımı, kilit, kapı, vites, park, tek pedal, sürüş modu, rejen, lastik) `sensorTs` önceliğiyle öne çıkarır. `acCurrentCode == 4` / `"MAX"` ve `charging == 0` temizleme kuralları gecikmeli/kısmi karelere karşı hem sunucuda hem iOS'ta korunur.
- Komutlar yine yalnızca sunucuya (`POST /api/mobile/action`) gider: desteklenen konfor ve şarj ayar komutları WebSocket ile araca yönlendirilir (`5 sn` zaman aşımı; `heated_seats` `10 sn`), bağlantı yok/zaman aşımında otomatik iSmart'a düşer, araç açık nedenle reddederse (hareket hâlinde şarj veya `allowRemoteCommands` kapalıysa) iSmart'a düşülmez. Geçersiz/boşluklu/sayısal olmayan parametreler HTTP `400 invalid_param` döner.
- iOS'ta yeni ekstra kontrol butonu eklenmedi; `LocationView` ve tam ekran `MgtMapSheetView` otomatik kamera takipli 1 Hz canlı harita, yön oku ve `"MG4Control 1 Hz"` OLED göstergesi aldı.
- Yükseltme sırası: önce SQLite yedeği alıp Oracle Cloud sunucusunu güncelleyin, sonra SideStore'dan `v1.2.0 (build 20)`, ardından araçta OTA ile `MG4Control v2.7.3.0` (`versionCode = 29`) kurun.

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
