# ساخت یک نود شبکهٔ سور (گام‌به‌گام)

این سند نصب یک **نود** Besu روی سرور لینوکسی است: نودی که به شبکهٔ آزمایشی سور (chain id `2620`) وصل می‌شود، همگام می‌شود و بلوک‌ها را می‌بیند. اگر قرار است این نود **ولیدیتور** شود، اول همین سند را تا آخر انجام دهید، بعد [validator-setup.md](validator-setup.md) را بخوانید.

همهٔ فایل‌های لازم آمادهٔ استفاده در پوشهٔ [`trial/`](trial/) هستند. هیچ فایلی را ویرایش یا با فایل دیگری ترکیب نمی‌کنید: فایل‌ها را همان‌طور که هستند در `/opt/sur` می‌گذارید و فقط دو چیز را خودتان می‌سازید: فایل `.env` (یک خط، IP سرور) و کلید نود.

## ساختار نهایی روی سرور

```
/opt/sur/
├── docker-compose.yml     ← از مخزن، بدون تغییر
├── config.toml            ← از مخزن، بدون تغییر
├── genesis.json           ← از مخزن، بدون تغییر (بایت‌به‌بایت)
├── static-nodes.json      ← از مخزن، بدون تغییر
├── check.sh               ← از مخزن؛ بررسی سلامت نود
├── SHA256SUMS             ← از مخزن؛ برای اطمینان از یکی‌بودن فایل‌ها
├── .env                   ← شما می‌سازید (گام ۵): فقط IP عمومی سرور
└── secrets/
    └── node.key           ← شما می‌سازید (گام ۶): کلید نود، فقط روی همین سرور
```

هر فایل چه کاری می‌کند و شما چه کاری با آن دارید:

| فایل | کار | شما |
|---|---|---|
| `docker-compose.yml` | اجرای Besu 26.9.0 با کاربر غیرریشه (uid `10001`)، پورت‌ها، healthcheck، چرخش لاگ؛ پیش از نود، مالک پوشهٔ داده را درست می‌کند | دست نمی‌زنید |
| `config.toml` | همهٔ تنظیم‌های Besu: شبکه 2620، بوت‌نود، حداقل قیمت گاز، RPC فقط محلی | دست نمی‌زنید؛ همهٔ نودها باید یکی باشند |
| `genesis.json` | بلوک صفر شبکه | دست نمی‌زنید؛ sha256 باید `f21f4fad…77bf` باشد |
| `static-nodes.json` | نودهایی که نود شما مستقیم (TCP) به آن‌ها وصل می‌شود | دست نمی‌زنید |
| `check.sh` | چند پرسش به RPC محلی و نمایش نتیجه | فقط اجرا می‌کنید |
| `.env` | `SUR_P2P_HOST` = IP عمومی ثابت همین سرور | می‌سازید |
| `secrets/node.key` | کلید خصوصی نود (۶۴ نویسهٔ hex) | می‌سازید و نگه می‌دارید |

## گام ۱. پیش‌نیاز سرور

- Ubuntu Server 24.04 LTS، IP عمومی ثابت، ساعت همگام با NTP (`timedatectl` باید `System clock synchronized: yes` بدهد)، دسترسی `sudo`.
- دست‌کم ۲ هسته، ۴ گیگابایت RAM و ۱۰۰ گیگابایت SSD (برای شبکهٔ آزمایشی دیسک کمتر فعلاً جواب می‌دهد).
- **اگر نود ولیدیتور می‌شود:** سرور باید **IP ایران** داشته باشد. Verifier مکان نود را با پایگاه GeoIP می‌سنجد؛ نود خارج از ایران رد می‌شود و مکان نامعلوم هم قبول نیست. برای نود معمولی (غیرولیدیتور) این شرط نیست.
- پورت `30303` (هم TCP و هم UDP) باید از اینترنت به سرور برسد. پورت‌های `8545` (RPC) و `9545` (متریک) هرگز عمومی نمی‌شوند.

## گام ۲. نصب Docker

```bash
sudo apt-get update
sudo apt-get install -y docker.io docker-compose-v2
sudo systemctl enable --now docker
docker --version && docker compose version
```

کاربر عادی را به گروه `docker` اضافه نکنید (عضو آن عملاً ریشه است)؛ دستورها را با `sudo docker` بزنید.

## گام ۳. ایمیج Besu

نسخهٔ سنجاق‌شدهٔ شبکه `hyperledger/besu:26.9.0` است (نه `latest`؛ عوض‌کردن نسخه تصمیم هماهنگ همهٔ ولیدیتورهاست).

```bash
sudo docker pull hyperledger/besu:26.9.0
```

اگر با `403 Forbidden` رد شد (از بعضی IPها Docker Hub بسته است)، از یک آینهٔ رجیستری بکشید و به نام اصلی برچسب بزنید. روی سرورهای داخل ایران `registry.docker.ir` جواب داده است:

```bash
sudo docker pull registry.docker.ir/hyperledger/besu:26.9.0
sudo docker tag registry.docker.ir/hyperledger/besu:26.9.0 hyperledger/besu:26.9.0
sudo docker image inspect hyperledger/besu:26.9.0 --format '{{range .RootFS.Layers}}{{.}} {{end}}'
```

فهرست هش لایه‌ها را با خروجی همین فرمان روی ماشینی که ایمیج را مستقیم از Docker Hub کشیده مقایسه کنید؛ باید دقیقاً یکی باشد (`Id` ایمیج ملاک نیست). اگر هیچ آینه‌ای نبود: روی ماشین دیگر `docker save hyperledger/besu:26.9.0 -o besu.tar` بزنید، فایل را (در صورت اتصال کند تکه‌تکه با `split -b 8M`) به سرور برسانید، `sha256sum` دو طرف را بسنجید و `sudo docker load -i besu.tar` بزنید.

## گام ۴. گذاشتن فایل‌ها در `/opt/sur`

مخزن را بگیرید و محتوای پوشهٔ `trial/` را در `/opt/sur` بگذارید:

```bash
git clone https://github.com/Sur-network/validator-node-guide.git
sudo mkdir -p /opt/sur
sudo cp validator-node-guide/trial/{docker-compose.yml,config.toml,genesis.json,static-nodes.json,check.sh,SHA256SUMS,.env.example} /opt/sur/
cd /opt/sur
sudo chmod 0644 docker-compose.yml config.toml genesis.json static-nodes.json SHA256SUMS
sudo chmod 0755 check.sh
sudo sha256sum -c SHA256SUMS
```

اگر از سرور به GitHub دسترسی ندارید، مخزن را روی ماشین دیگری بگیرید و پوشهٔ `trial/` را با `scp` بفرستید؛ نتیجه یکی است. خروجی `sha256sum -c` باید برای هر پنج فایل `OK` باشد. اگر `genesis.json` یا `config.toml` `FAILED` شد، فایل را دوباره بگیرید؛ هرگز فایل «تقریباً مشابه» نگذارید، چون نودی که genesis دیگری داشته باشد هیچ‌وقت به شبکه وصل نمی‌شود.

هش اعلام‌شدهٔ genesis: `f21f4fad1a71b6a5a4eccf9a0189e221ad0929cff27de396366667b35b5a77bf`.

## گام ۵. فایل `.env`

```bash
cd /opt/sur
sudo cp .env.example .env
sudo nano .env          # SUR_P2P_HOST=<IP عمومی ثابت همین سرور>
sudo chmod 0600 .env
```

محتوای `.env` فقط یک خط است، مثلاً `SUR_P2P_HOST=203.0.113.10` (IP نمونه؛ IP واقعی سرور خودتان را بگذارید). این IP در enode نود شما به همتاها اعلام می‌شود؛ اگر غلط باشد، همتاها نمی‌توانند به شما وصل شوند.

## گام ۶. ساخت کلید نود

کلید نود را **روی خود سرور** می‌سازید تا هیچ‌جا منتقل نشود. قالب فایل: ۶۴ نویسهٔ hex، **بدون** `0x`، بدون خط جدید؛ Besu فایلی را که با `0x` شروع شود یا خط اضافه داشته باشد نمی‌پذیرد.

```bash
cd /opt/sur
sudo mkdir -p secrets
openssl rand -hex 32 | tr -d '\n' | sudo tee secrets/node.key > /dev/null
sudo chown 10001:10001 secrets/node.key secrets
sudo chmod 0400 secrets/node.key
sudo chmod 0500 secrets
```

(کانتینر با uid `10001` اجرا می‌شود، پس فایل و پوشه باید مال همان uid باشند. اگر مالک اشتباه باشد Besu با پیام گمراه‌کنندهٔ `Supplied file does not contain valid keyPair` یا `Private key file doesn't exist` می‌افتد.)

آدرس اپراتور و شناسهٔ نود را از روی همین کلید بگیرید (به هر دو بعداً نیاز دارید؛ خود کلید را هرگز به کسی نمی‌دهید). فقط خود فایل کلید به کانتینر داده می‌شود، نه پوشهٔ `secrets`:

```bash
mkdir -p /tmp/sur-keyinfo && chmod 777 /tmp/sur-keyinfo
sudo docker run --rm --user 10001:10001 \
  -v /opt/sur/secrets/node.key:/k/node.key:ro -v /tmp/sur-keyinfo:/o \
  hyperledger/besu:26.9.0 --data-path=/tmp/d \
  public-key export-address --node-private-key-file=/k/node.key --to=/o/node.addr
sudo docker run --rm --user 10001:10001 \
  -v /opt/sur/secrets/node.key:/k/node.key:ro -v /tmp/sur-keyinfo:/o \
  hyperledger/besu:26.9.0 --data-path=/tmp/d \
  public-key export --node-private-key-file=/k/node.key --to=/o/node.pub
echo "آدرس اپراتور: $(cat /tmp/sur-keyinfo/node.addr)"
echo "شناسهٔ نود:   $(cat /tmp/sur-keyinfo/node.pub)"
rm -rf /tmp/sur-keyinfo
```

- **آدرس اپراتور:** ۴۲ نویسه با `0x`؛ آدرس زنجیره‌ای نود (همان که بلوک امضا می‌کند). این آدرس از کلید نود به‌دست می‌آید و باید با کلید کیف‌پول مالک **متفاوت** باشد.
- **شناسهٔ نود (node id):** `0x` و ۱۲۸ نویسهٔ hex. اپ ولیدیتور آن را بدون `0x` (یا به‌صورت enode کامل) می‌پذیرد.

**پشتیبان:** از `secrets/node.key` یک نسخهٔ رمزشده در جایی امن و جدا از سرور نگه دارید. کلید از دست برود یعنی نود شما دیگر بلوک نمی‌سازد و enode‌اش هم عوض می‌شود؛ کلید لو برود یعنی دیگری به نام شما بلوک می‌سازد. کلید نود هرگز در Git، ایمیل یا چت نمی‌آید.

## گام ۷. فایروال

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp
sudo ufw allow 30303/tcp
sudo ufw allow 30303/udp
sudo ufw --force enable
```

**هشدار:** `ufw` پورت‌هایی را که خود Docker منتشر می‌کند فیلتر **نمی‌کند** (Docker از مسیر FORWARD/DNAT می‌گذرد). برای محدودکردن `30303` به نودهای شبکه از فایروال بیرونی (پنل ابری/دیتاسنتر) یا قاعده در زنجیرهٔ `DOCKER-USER` استفاده کنید. نیازی به این کار برای RPC و متریک نیست: `docker-compose.yml` آن‌ها را فقط روی `127.0.0.1` سرور باز می‌کند؛ هرگز آن را به `0.0.0.0` تغییر ندهید (API ‏`ADMIN` در RPC فعال است).

## گام ۸. اجرا

```bash
cd /opt/sur
sudo docker compose config -q && echo OK      # بررسی نحو و وجود .env
sudo docker compose up -d
sudo docker logs -f sur-validator              # خروج با Ctrl+C؛ نود را نمی‌بندد
```

در لاگ شروع باید این‌ها را ببینید: `Network Id: 2620`، `Resolved 1 bootnodes.`، و خط `Enode URL enode://…@<IP شما>:30303`. اولین بار Besu حدود یک دقیقه برای بالاآمدن لازم دارد.

## گام ۹. بررسی سلامت

```bash
bash /opt/sur/check.sh
```

نتیجهٔ درست: `chain id = 0xa3c`، هش بلوک صفر درست، دست‌کم یک همتا، بالارفتن ارتفاع بلوک (هر ۳ ثانیه یکی)، «همگام است» و فهرست ولیدیتورهای فعال. همگام‌شدن کامل از بلوک صفر بسته به ارتفاع شبکه چند دقیقه تا چند ده دقیقه طول می‌کشد؛ تا آن موقع `eth_syncing` مقدار می‌دهد و ارتفاع شما از شبکه عقب است. پیام تکراری `Unable to find sync target. Waiting for 5 peers minimum` در شبکهٔ کوچک فقط اطلاع است، نه خطا.

ارتفاع شبکه را از اکسپلورر (`https://surplorer.surnet.ir`) یا RPC عمومی (`https://rpc.surnet.ir`، chain id `2620`) هم می‌توانید ببینید.

**نتیجه‌ها یعنی چه:**

| نتیجه | معنا |
|---|---|
| هش بلوک صفر فرق دارد | `genesis.json` درست نیست، یا روی این سرور داده از شبکهٔ قبلی مانده (بخش «شبکه از نو شروع شد» پایین) |
| همتا صفر است | IP در `.env` غلط است، پورت `30303` TCP/UDP بسته است، یا (برای UDP بسته) فقط `static-nodes.json` کار می‌کند؛ چند دقیقه صبر و لاگ را ببینید |
| ارتفاع ثابت است | همتا ندارد یا هنوز همگام‌سازی نشده |

## نگهداری

- **لاگ:** `sudo docker logs --tail 100 sur-validator`
- **ری‌استارت:** `cd /opt/sur && sudo docker compose restart` (توقف تمیز تا ۶۰ ثانیه فرصت دارد).
- **توقف:** `sudo docker compose stop`؛ **بازکردن دوباره:** `sudo docker compose up -d`.
- **به‌روزرسانی Besu یا فایل‌ها:** فقط با اعلام هماهنگ شبکه. فایل‌های تازه را از مخزن بگیرید، دوباره `sha256sum -c SHA256SUMS` بزنید و `sudo docker compose up -d` (تغییر نسخه یعنی تغییر `image:` در `docker-compose.yml` که خودش در مخزن عوض می‌شود).
- **شبکه از نو شروع شد (genesis تازه):** گاهی شبکهٔ آزمایشی با genesis جدید از صفر شروع می‌شود. وقتی اعلام شد: `cd /opt/sur && sudo docker compose down`، سپس `sudo docker volume rm sur-validator-data`، فایل‌های تازه (`genesis.json` و در صورت تغییر بقیه) را جایگزین کنید، `sha256sum -c`، و `sudo docker compose up -d`. **کلید نود (`secrets/node.key`) و `.env` را نگه دارید**؛ فقط داده پاک می‌شود.

## عیب‌یابی

| نشانه | علت و راه‌حل |
|---|---|
| `SUR_P2P_HOST را در .env بگذارید` | فایل `.env` نیست یا خالی است (گام ۵). |
| `Data directory is not writable: /data` | سرویس `init-permissions` اجرا نشده؛ با `sudo docker compose up -d` (نه `docker run` دستی) بالا بیاورید و لاگ `docker compose logs init-permissions` را ببینید. |
| `Supplied file does not contain valid keyPair` / `Private key file doesn't exist` | فایل کلید مالک اشتباه دارد (باید `10001:10001` و `0400` باشد)، با `0x` شروع می‌شود، یا خط جدید/فاصلهٔ اضافه دارد (گام ۶). |
| Besu با کد ۲ می‌افتد | `config.toml`، `genesis.json` یا `static-nodes.json` برای کاربر `10001` خوانا نیست (`chmod 0644`). |
| `Invalid enode URL syntax` | `docker-compose.yml` را ویرایش کرده‌اید و دو پرچم `--Xdns-*` از آن افتاده. فایل اصلی را دوباره بگیرید. |
| `docker pull` با `403` | از آینهٔ رجیستری بکشید (گام ۳). |
| `ssh`: «REMOTE HOST IDENTIFICATION HAS CHANGED» | کلید میزبان سرور عوض شده؛ **هرگز** چک کلید میزبان را خاموش نکنید. اثر انگشت را از کنسول ارائه‌دهندهٔ سرور تأیید کنید. |
