# MG Takip · Öz Sunucu (Self-Hosted)

MG4 için kendi ucuz VPS'inizde 7/24 çalışan **FastAPI + SQLite (WAL) + Caddy (otomatik HTTPS)** sunucusu.

- **1 Hz telemetri kaydı** (MG4Control'den gzip sıkıştırmalı 30 saniyelik paketler, ham veri süresiz saklanır)
- **12V dostu adaptif SAIC iSmart sorgulama** (MG4Control son 5 dk içinde veri gönderdiyse sorguyu atlar; parkta `20 dk`, gece `00:00–07:00` arası `60 dk`)
- **Dinamik enerji maliyeti** (`TL/kWh`, son 10 şarjın ağırlıklı ortalaması + tekil fatura düzenleme)
- **OLED monokrom web paneli** (`SoC → kW` şarj eğrisi, 2 şarj karşılaştırma, renkli GPS rota haritası, rakım/rejen, batarya sağlığı, lastik, aylık rapor, CSV/GPX indirme)
- **Günlük otomatik SQLite yedek** (çevrimiçi gzip, en yeni 7 yedek saklanır)
- **Yalnızca yazma yetkili cihaz anahtarı** (`X-Device-Key` araç komutu gönderemez veya panel verisi okuyamaz)

---

## 1. Uygun VPS Seçimi

| Sağlayıcı | Plan | Tahmini Ücret | Not |
|---|---|---|---|
| **Oracle Cloud Always Free** | ARM Ampere (1–4 OCPU, 6–24 GB RAM) | **0 € / ay** | Kart doğrulama gerekir; İstanbul/Frankfurt seçilebilir. |
| **Hetzner Cloud** | CAX11 (ARM, 2 vCPU, 4 GB RAM, 40 GB SSD) | **~3,8 € / ay** | Çok stabil, kurulumu hızlı. |
| **Netcup / Contabo** | Giriş VPS | **~2–4 € / ay** | Bütçe dostu alternatif. |

Ubuntu 22.04 veya 24.04 kurun. Güvenlik duvarında (ve Oracle ise VCN Security List'te) **TCP 80** ve **TCP/UDP 443** portlarını açın.

---

## 2. Alan Adı Olmadan Ücretsiz HTTPS

Domain satın almanız gerekmez; **Caddy** otomatik Let's Encrypt sertifikası alır:

- **Seçenek A — `sslip.io` (En hızlısı):** Sunucu IP'niz `123.45.67.89` ise `.env` içine:
  ```env
  MGT_DOMAIN=123-45-67-89.sslip.io
  ```
- **Seçenek B — DuckDNS (Önerilen):** [duckdns.org](https://www.duckdns.org/) üzerinden ücretsiz `mg4-takip.duckdns.org` alıp sunucu IP'nize yönlendirin. Dinamik IP kullanıyorsanız `.env` içine `MGT_DUCKDNS_SUBDOMAIN` ve `MGT_DUCKDNS_TOKEN` yazıp `--profile duckdns` ile başlatın.

---

## 3. Kurulum

Sunucuda Docker kurulu değilse:
```bash
curl -fsSL https://get.docker.com | sh
sudo usermod -aG docker $USER
```
*(Oturumu kapatıp tekrar açın.)*

Depoyu çekip `server/` dizininde ayarlayın:
```bash
git clone https://github.com/sensoyg/mg_takip_ios.git
cd mg_takip_ios/server
cp .env.example .env
nano .env
```

`.env` içinde en az şu 3 alanı doldurun:
- `MGT_DOMAIN`
- `MGT_ADMIN_EMAIL`
- `MGT_ADMIN_PASSWORD` (güçlü bir parola seçin)

Veri klasörü izinlerini konteyner kullanıcısına (`uid 1000`) verin ve başlatın:
```bash
mkdir -p data/backups
sudo chown -R 1000:1000 data
docker compose up -d --build
```
*(DuckDNS otomatik güncelleyici gerekiyorsa: `docker compose --profile duckdns up -d --build`)*

Log ve sağlık kontrolü:
```bash
docker compose ps
docker compose logs -f api caddy
curl -s https://YOUR-DOMAIN/healthz
```

---

## 4. İlk Yapılandırma

1. Tarayıcıda `https://YOUR-DOMAIN` adresini açın ve `.env` içindeki admin e-posta/şifrenizle giriş yapın.
2. **Ayarlar → SAIC iSmart Hesabı** bölümünden bölge (`TR`), e-posta/telefon ve şifrenizi doğrulayıp bağlayın. Şifreniz AES-256-GCM ile şifrelenerek saklanır.
3. **Ayarlar → MG4Control Yazma Anahtarları** bölümünden yeni bir anahtar oluşturun (`mgt_dev_...`). Anahtar **yalnızca bir kez** gösterilir.
4. Araçtaki **MG4Control** uygulamasında **Bulut Eşitleme** ayarlarına:
   - Sunucu URL: `https://YOUR-DOMAIN`
   - Cihaz Anahtarı: `mgt_dev_...`
   girin ve **Bağlantıyı Test Et**'e basın.

---

## 5. Yedekleme ve Geri Yükleme

- Yedekler her gün **04:00 (`MGT_TZ`)** civarında `./data/backups/mgtakip-YYYYMMDD-HHMMSS.sqlite.gz` olarak alınır ve en yeni **7** yedek tutulur.
- Web panelinde **Ayarlar → SQLite Yedekleri** üzerinden anlık yedek alıp indirebilirsiniz.

Geri yükleme:
```bash
cd mg_takip_ios/server
docker compose stop api
gunzip -c data/backups/mgtakip-YYYYMMDD-HHMMSS.sqlite.gz > data/mgtakip-server.sqlite
rm -f data/mgtakip-server.sqlite-wal data/mgtakip-server.sqlite-shm
sudo chown 1000:1000 data/mgtakip-server.sqlite
docker compose start api
```

---

## 6. Güncelleme

Çalışan sunucu için [Bölüm 8’deki yedekli güncelleme komutunu](../AI_HANDOFF.md#8-oracle-cloud-sunucu-operasyon-rehberi) kullanın. WAL modunda açık veritabanını tek dosya olarak kopyalamayın. Komut SQLite Backup API ile yedek alır ve bütünlük denetimi başarısız olursa güncellemeyi durdurur. Manuel `pre-update-*.sqlite` kopyaları sıkıştırılmamıştır ve günlük yedeklerin saklama sınırına dahil değildir.
