# نصب نود ولیدیتور سور (Besu، QBFT) و ثبت آن به‌عنوان ولیدیتور

> **وضعیت این سند:** بخش‌های ۲ تا ۱۰ (نصب، فایل‌ها، کلید، فایروال، همتاها، اجرا و بررسی سلامت) روی یک سرور واقعی Ubuntu 24.04 در شبکهٔ آزمایشی اجرا و آزموده شد: نود به‌عنوان دنبال‌کننده به شبکه وصل شد و هش بلوک صفرش با بقیهٔ نودها یکی بود. **بخش ۱۱ (ثبت به‌عنوان ولیدیتور) هنوز روی شبکه آزموده نشده است.** هر بخشی که آزموده نشده با برچسب **[آزموده‌نشده]** مشخص است.

## ۰. پیش از شروع: دو چیز جدا

یک ولیدیتور سور دو کار جدا دارد و ترتیب مهم است:

1. **نود:** یک سرور که Besu را اجرا می‌کند و کلید خودش (کلید اپراتور) را دارد.
2. **ثبت روی قرارداد:** حساب مالک (owner) صندلی ولیدیتور، آدرس کلید نود را در قرارداد `ValidatorsRegistry` به‌عنوان «اپراتور» خود ثبت می‌کند، و بعد **Verifier** فعال‌سازی را ثبت می‌کند. تا این دو انجام نشود نود فقط همگام می‌شود و بلاک نمی‌سازد.

دو حساب/کلید را با هم اشتباه نگیرید:

| | کجاست | کار |
|---|---|---|
| **کلید مالک** (owner) | کیف‌پول شما، **هرگز روی سرور نود نمی‌آید** | رأی، وثیقه، سود، تراکنش ثبت اپراتور |
| **کلید اپراتور** (node key) | فقط فایل روی سرور نود | امضای بلاک‌ها؛ آدرسش را به قرارداد می‌دهید |

## ۱. پیش‌نیازهای سرور

- Ubuntu Server 24.04 LTS، IP عمومی ثابت، ساعت همگام با NTP (`timedatectl` باید `System clock synchronized: yes` بدهد).
- حداقل سند: ۲ هسته، ۴ گیگابایت RAM، ۱۰۰ گیگابایت SSD. برای شبکهٔ آزمایشی دیسک کمتر (مثلاً ۴۰ گیگابایت آزاد) فعلاً کافی است ولی برای شبکهٔ نهایی کافی نیست.
- دسترسی `sudo`.
- پورت `30303` (TCP و UDP) باید از اینترنت یا دست‌کم از نودهای شبکه به سرور برسد. پورت‌های RPC (`8545`) و متریک (`9545`) هرگز عمومی نمی‌شوند.

## ۲. نصب Docker

```bash
sudo apt-get update
sudo apt-get install -y docker.io docker-compose-v2      # مخزن اوبونتو؛ اگر مخزن رسمی Docker در دسترس بود از آن هم می‌شود
sudo systemctl enable --now docker
docker --version && docker compose version
```

کاربر عادی را به گروه `docker` اضافه نکنید؛ دستورها را با `sudo docker` بزنید (عضو گروه `docker` عملاً ریشه است).

## ۳. پوشه‌ها و کاربر اجرای کانتینر

کانتینر با uid اختصاصی `10001` اجرا می‌شود (نه uid `1000` که معمولاً کاربر ورود است).

```bash
sudo mkdir -p /opt/sur/secrets
sudo chmod 0755 /opt/sur
sudo chmod 0700 /opt/sur/secrets      # بعد از ساخت کلید (بخش ۶) مالکش uid 10001 و مجوزش 0500 می‌شود
```

## ۴. ایمیج Besu

نسخهٔ سنجاق‌شدهٔ شبکه: `hyperledger/besu:26.9.0` (بدون `latest`؛ تغییر نسخه تصمیم هماهنگ همهٔ ولیدیتورهاست).

```bash
sudo docker pull hyperledger/besu:26.9.0
```

اگر کشیدن ایمیج با خطای `403 Forbidden` رد شد (از بعضی IPها Docker Hub بسته است)، اول از یک **آینهٔ رجیستری** که از سرور در دسترس است بکشید. روی یک سرور داخل ایران `registry.docker.ir` جواب داد (`docker.arvancloud.ir` خطای `502` داد):

```bash
sudo docker pull registry.docker.ir/hyperledger/besu:26.9.0
sudo docker tag registry.docker.ir/hyperledger/besu:26.9.0 hyperledger/besu:26.9.0
# اصالت را بسنجید: لایه‌های ایمیج باید با ایمیج مرجع شبکه یکی باشد
sudo docker image inspect hyperledger/besu:26.9.0 --format '{{range .RootFS.Layers}}{{.}} {{end}}'
```

فهرست هش لایه‌ها (`RootFS.Layers`) را با همان فرمان روی ماشینی که ایمیج مرجع را دارد مقایسه کنید؛ باید دقیقاً یکی باشد (هش خود ایمیج `Id` بسته به نحوهٔ pull فرق می‌کند و ملاک نیست). اگر آینه هم نبود، ایمیج را روی یک ماشین دیگر بکشید و منتقل کنید (انتقال ۵۵۰ مگابایتی روی خط کند چند ساعت طول می‌کشد):

```bash
# روی ماشینی که ایمیج را دارد
docker save hyperledger/besu:26.9.0 -o besu-26.9.0.tar
sha256sum besu-26.9.0.tar
split -b 8M -d besu-26.9.0.tar besu-part-       # اگر اتصال شما قطع‌وصل می‌شود: تکه‌تکه بفرستید
# بعد از رساندن همهٔ تکه‌ها به سرور
cat besu-part-* > besu-26.9.0.tar && sha256sum besu-26.9.0.tar      # باید با هش مبدأ یکی باشد
sudo docker load -i besu-26.9.0.tar
```

## ۵. فایل‌های شبکه

از مخزن/بستهٔ اعلام‌شدهٔ شبکه این فایل‌ها را بگیرید و در `/opt/sur` بگذارید:

| فایل | توضیح |
|---|---|
| `genesis.json` | **همان فایل اعلام‌شدهٔ شبکه، بایت به بایت.** هش را با sha256 اعلام‌شده بسنجید: `sha256sum /opt/sur/genesis.json`. |
| `config.toml` | پیکربندی Besu (chain id 262، QBFT، `sync-mode=FULL`، RPC فقط محلی) |
| `static-nodes.json` | enode نودهای شناخته‌شده (بوت‌نود یا نودهای ولیدیتورهای دیگر)؛ بخش ۸ را ببینید |
| `docker-compose.yml` و `.env.example` | اجرای نود |

```bash
sudo chmod 0644 /opt/sur/genesis.json /opt/sur/config.toml /opt/sur/static-nodes.json
cd /opt/sur && sudo cp .env.example .env
```

در `.env` این مقدارها را بگذارید:

```
SUR_P2P_HOST=<IP عمومی همین سرور>
SUR_GENESIS_FILE=/opt/sur/genesis.json
SUR_CONFIG_FILE=/opt/sur/config.toml
SUR_STATIC_NODES_FILE=/opt/sur/static-nodes.json
SUR_NODE_KEY_FILE=/opt/sur/secrets/node.key
```

به‌جای ویرایش `docker-compose.yml`، کنارش یک فایل `docker-compose.override.yml` بگذارید تا فایل‌های اعلام‌شدهٔ شبکه دست نخورند و چک‌سامشان معتبر بماند (Docker Compose این فایل را خودکار با فایل اصلی ادغام می‌کند):

```yaml
services:
  validator:
    user: "10001:10001"
    command:                                   # همان آرگومان‌های فایل اصلی + بوت‌نود (بخش ۸)
      - --config-file=/config/config.toml
      - --p2p-host=${SUR_P2P_HOST}
      - --Xdns-enabled=true
      - --Xdns-update-enabled=true
      - --bootnodes=enode://<کلید عمومی بوت‌نود>@<نام دامنهٔ بوت‌نود>:30303
```

`command` در override جایگزین کل فهرست فایل اصلی می‌شود، پس چهار آرگومان اول را حتماً تکرار کنید. فایل‌ها را مالک root و `0644` بگذارید و `.env` را `0600`.

## ۶. ساخت کلید نود (کلید اپراتور)

کلید را **روی خود سرور نود** بسازید تا هیچ‌جا منتقل نشود. قالب فایل: ۶۴ نویسهٔ hex، **بدون** `0x`، بدون خط جدید (Besu فایلی که با `0x` شروع شود را نمی‌پذیرد).

```bash
cd /opt/sur/secrets
openssl rand -hex 32 | tr -d '\n' | sudo tee node.key > /dev/null
sudo chown 10001:10001 node.key && sudo chmod 0400 node.key
sudo chown 10001:10001 /opt/sur/secrets && sudo chmod 0500 /opt/sur/secrets
```

آدرس اپراتور را از روی همین کلید به‌دست آورید (این آدرس را بعداً به قرارداد می‌دهید؛ خود کلید را به کسی نمی‌دهید):

```bash
mkdir -p /tmp/addr && chmod 777 /tmp/addr
sudo docker run --rm --user 10001:10001 \
  -v /opt/sur/secrets/node.key:/k/node.key:ro -v /tmp/addr:/o \
  hyperledger/besu:26.9.0 --data-path=/tmp/d \
  public-key export-address --node-private-key-file=/k/node.key --to=/o/node.addr
cat /tmp/addr/node.addr; echo; rm -rf /tmp/addr
```

**فقط خود فایل کلید را mount کنید، نه پوشهٔ `secrets` را.** پوشهٔ `secrets` با مجوز `0700` و مالک root است و کاربر `10001` داخل کانتینر نمی‌تواند وارد آن شود؛ در آن حالت Besu با پیام گمراه‌کنندهٔ `Private key file doesn't exist` خارج می‌شود. (در آزمون روی سرور واقعی دیده شد.)

آدرس خروجی (۴۲ نویسه، با `0x`، حروف کوچک) همان «آدرس اپراتور» است. کلید عمومی (برای enode) را هم می‌توانید با `public-key export --to=...` بگیرید.

**پشتیبان:** از `node.key` یک نسخهٔ رمزشده بگیرید و در جایی امن (جدا از سرور) نگه دارید. کلید از دست برود یعنی نود شما دیگر بلاک نمی‌سازد؛ کلید لو برود یعنی دیگری با نام شما بلاک می‌سازد. روی همین فایل است که enode نود بسته شده است؛ با تغییر کلید، enode عوض می‌شود.

> اگر خود Besu کلید را بسازد (با اجرای `public-key export-address` روی مسیر کلیدِ ناموجود) هم همین قالب تولید می‌شود؛ روش بالا فقط قابل‌پیش‌بینی‌تر است. **[آزموده‌نشده روی سرور واقعی]**

## ۷. فایروال

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 22/tcp
sudo ufw allow 30303/tcp
sudo ufw allow 30303/udp
sudo ufw --force enable
```

**هشدار مهم:** قواعد `ufw` پورت منتشرشدهٔ Docker را فیلتر **نمی‌کنند**؛ Docker پورت `30303` را از مسیر `DOCKER-USER`/`FORWARD` باز می‌کند و `ufw allow/deny` روی آن اثر ندارد. بنابراین پورت `30303` را با یکی از این‌ها مدیریت کنید: فایروال بیرونی (ابری/دیتاسنتر)، یا قاعده در زنجیرهٔ `DOCKER-USER`. در شبکهٔ آزمایشی می‌توان `30303` را باز گذاشت (P2P بدون احراز هویت چیز حساسی نمی‌دهد)، ولی **RPC و متریک را هرگز** روی `0.0.0.0` منتشر نکنید؛ `docker-compose.yml` آن‌ها را فقط روی `127.0.0.1` میزبان باز می‌کند. **[آزموده‌نشده روی Ubuntu واقعی]**

## ۸. همتاها (چگونه نود شما شبکه را پیدا می‌کند)

نود شما باید دست‌کم یک نود دیگر را بشناسد. در `static-nodes.json` یک یا چند enode بگذارید:

```json
[
  "enode://<۱۲۸ نویسهٔ hex کلید عمومی>@<IP یا نام>:30303"
]
```

enode هر نود را صاحب آن نود با `admin_nodeInfo` می‌گیرد:

```bash
curl -s -X POST -H 'Content-Type: application/json' --data '{"jsonrpc":"2.0","id":1,"method":"admin_nodeInfo","params":[]}' http://127.0.0.1:8545
```

(در `enode` برگشتی، IP را با IP عمومی نود جایگزین کنید.) اگر در enode **نام DNS** بگذارید، کیت دو پرچم `--Xdns-enabled=true --Xdns-update-enabled=true` را در `docker-compose.yml` دارد؛ بدون آن‌ها Besu 26.9.0 با «Invalid enode URL syntax» بالا نمی‌آید.

**بوت‌نود شبکه با نام دامنه:** ساده‌ترین راه، دادن enode بوت‌نود (با نام دامنه، نه IP) به `--bootnodes` در `docker-compose.override.yml` است (بخش ۵). در این حالت `static-nodes.json` می‌تواند `[]` بماند و بقیهٔ نودها را کشف همتا (`discovery`) پیدا می‌کند. در لاگ شروع باید `Resolved 1 bootnodes.` ببینید. (آزموده روی سرور واقعی: نود به بوت‌نود و دو نود دیگر شبکه وصل شد.)

## ۹. اجرا

```bash
cd /opt/sur
sudo docker compose config > /dev/null          # بررسی نحو و متغیرها
sudo docker compose up --no-start               # ساخت حجم داده
# یک‌بار؛ بدون آن: «Data directory is not writable». از خود ایمیج Besu استفاده می‌کند، پس ایمیج دیگری دانلود نمی‌شود.
# نام حجم = SUR_VOLUME_NAME در .env (پیش‌فرض sur-validator-data)
sudo docker run --rm --user 0 --entrypoint chown -v sur-validator-data:/data hyperledger/besu:26.9.0 -R 10001:10001 /data
sudo docker compose up -d
sudo docker logs -f sur-validator                 # نام کانتینر = SUR_CONTAINER_NAME
```

## ۱۰. بررسی سلامت نود (پیش از ثبت‌نام)

```bash
rpc() { curl -s -X POST -H 'Content-Type: application/json' --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":[$2]}" http://127.0.0.1:8545; echo; }
rpc eth_chainId               # "0xa3c" (= 2620، شبکهٔ آزمایشی؛ در شبکهٔ اصلی "0x106" = 262)
rpc net_peerCount             # باید > 0 شود
rpc eth_blockNumber           # باید با هر چند ثانیه بالا برود تا به بلاک شبکه برسد (همگام‌سازی)
rpc qbft_getValidatorsByBlockNumber '"latest"'    # فهرست آدرس‌های اپراتور ولیدیتورهای فعال
rpc eth_getBlockByNumber '"0x0",false'            # «hash» بلوک صفر باید با هش اعلام‌شدهٔ شبکه یکی باشد
rpc admin_peers                                    # در هر همتا protocols.eth.head؛ پیش از شروع تولید بلوک همان هش بلوک صفر است
```

همتایی که genesis دیگری دارد وصل نمی‌ماند؛ پس اگر `net_peerCount` بزرگ‌تر از صفر است و هش بلوک صفر شما با هش اعلام‌شده یکی است، روی شبکهٔ درست هستید. تا زمان genesis نرسیده، ارتفاع `0` می‌ماند و این عادی است. پیام تکراری `Unable to find sync target. Waiting for 5 peers minimum` در شبکهٔ کوچک فقط اطلاع است، نه خطا.

نود را **تا زمانی که کاملاً همگام نشده، پایدار نشده و دست‌کم یک همتا ندارد** فعال نکنید. قاعدهٔ حیاتی شبکه: ولیدیتوری که فعال شده ولی نودش بالا نیست، اجماع را قفل می‌کند.

## ۱۱. ثبت به‌عنوان ولیدیتور

دو مسیر وجود دارد.

### مسیر الف — ورود عادی (شبکهٔ نهایی): نیاز به احراز هویت

حساب مالک باید:
1. هویتش در `IdentityRegistry` **کاملاً تأییدشده** باشد (احراز هویت/KYC)؛
2. قرارداد ولیدیتور را با بنیاد امضا کرده و هش متن امضاشده را داشته باشد؛
3. `requestMembership(operator, agreementHash)` را با پرداخت **وثیقه + کارمزد عضویت** (`msg.value` = وثیقهٔ ورود + کارمزد؛ مقدار دقیق را از `entryCollateral()` و `currentMembershipFee()` بخوانید) بفرستد؛
4. دورهٔ آزمایشی ۷ روزه (`Probation`) را بگذراند؛
5. Verifier نود را ببیند و `recordActivation` را ثبت کند (حداکثر یک ورودی پولی در هر هفته).

اگر هویت تأیید نشده باشد، مرحلهٔ ۳ با خطای `identity not fully verified` رد می‌شود.

### مسیر ب — صندلی مؤسس در genesis (شبکهٔ آزمایشی): بدون KYC، بدون وثیقه، بدون دورهٔ آزمایشی

در شبکهٔ آزمایشی، مؤسسان در genesis با وضعیت `Probation` و علامت `isFounder` نوشته شده‌اند. برای آن‌ها:
- احراز هویت لازم نیست (فقط `requestMembership` آن را می‌خواهد و مؤسس از آن رد نمی‌شود)؛
- وثیقه و کارمزد ندارند؛
- دورهٔ آزمایشی ۷ روزه برایشان لازم نیست و در یک ورودی ثبت اپراتور + فعال‌سازی آغاز می‌شود.

دو تراکنش لازم است:

**قدم ۱ — حساب مالک، آدرس اپراتور (بخش ۶) را ثبت می‌کند.** مالک از کیف‌پول خودش، روی شبکهٔ سور (شبکهٔ آزمایشی: chain id 2620؛ شبکهٔ اصلی: 262)، این تابع را روی `ValidatorsRegistry` صدا می‌زند:

```
setOperator(address newOperator)      // newOperator = آدرس اپراتور از بخش ۶
```

این تابع فقط وقتی کار می‌کند که وضعیت مالک `Probation` (یا `Demoted`/`SelfSuspended`) باشد؛ برای مالکِ `Active` دو مرحله‌ای است (`proposeOperator` + تأیید Verifier). مالک برای گاز موجودی کافی در حساب خود لازم دارد.

**قدم ۲ — Verifier فعال‌سازی را ثبت می‌کند.** فقط آدرسی که در `ValidatorsRegistry.verifier()` ثبت است این تابع را می‌تواند صدا بزند:

```
recordActivation(address candidate, bytes32 evidenceHash)    // candidate = آدرس مالک؛ evidenceHash = هش بستهٔ شواهد
```

Verifier باید پیش از این‌ها بررسی کرده باشد که نود شما بالا، همگام و قابل‌دسترس است (بخش ۱۰). `evidenceHash` هش بستهٔ شواهد این بررسی است؛ قرارداد در این تابع مقدار صفر را رد نمی‌کند، ولی مقدار معنادار (هش یادداشت بررسی) بگذارید.

بعد از قدم ۲ نود شما در فهرست ولیدیتورهای QBFT می‌آید و از بلاک بعدی در چرخهٔ ساخت بلاک شرکت می‌کند.

## ۱۲. بررسی بعد از فعال‌سازی

```bash
rpc qbft_getValidatorsByBlockNumber '"latest"'    # آدرس اپراتور شما باید در فهرست باشد
```

بعد از چند دقیقه، در لاگ نود (`docker logs sur-validator`) باید بلاک‌هایی که خودتان پیشنهاد/امضا می‌کنید دیده شود، و `eth_getBlockByNumber` بلاک‌هایی با `miner` برابر آدرس اپراتور شما نشان بدهد.

**هشدار دربارهٔ تعداد ولیدیتورها:** در QBFT با ۲ ولیدیتور، برای هر بلاک **هر دو** باید امضا کنند (حد نصاب ۲ از ۲)؛ اگر یکی از دو نود خاموش یا از دسترس خارج شود، زنجیره می‌ایستد. تحمل خطا از ۴ ولیدیتور شروع می‌شود (یک نود خراب را تحمل می‌کند). پس در شبکهٔ دو‌ولیدیتوره هر دو نود باید همیشه روشن و در دسترس هم باشند.

## ۱۳. عیب‌یابی رایج

| نشانه | علت و راه‌حل |
|---|---|
| `Failed to start Besu: Data directory is not writable: /data` | حجم داده برای uid کانتینر `chown` نشده (بخش ۹). |
| `Supplied file does not contain valid keyPair` | فایل کلید مالک اشتباه دارد (باید uid کانتینر باشد، `0400`) یا با `0x` شروع می‌شود یا خط جدید/فاصلهٔ اضافه دارد. |
| Besu با کد ۲ می‌افتد | `config.toml`، `genesis.json` یا `static-nodes.json` برای uid کانتینر خوانا نیست (`chmod 0644`). |
| `Invalid enode URL syntax` | در enode نام DNS هست و پرچم‌های `--Xdns-*` در compose نیست. |
| `net_peerCount` صفر می‌ماند | enode همتا غلط است، IP عمومی در `SUR_P2P_HOST` غلط است، یا `30303` (TCP/UDP) بسته است. |
| زنجیره بلاک جدید نمی‌سازد | تا زمان genesis نرسیده Besu بلاک نمی‌سازد؛ یا اجماع به‌خاطر نبودن نود یک ولیدیتور فعال قفل شده (بخش ۱۲). |
| `ssh`: «REMOTE HOST IDENTIFICATION HAS CHANGED» | کلید میزبان سرور عوض شده؛ **هرگز** چک کلید میزبان را خاموش نکنید. اثر انگشت را از کنسول ارائه‌دهندهٔ سرور با `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` تأیید کنید. |

## ۱۴. نگهداری

- **ری‌استارت:** `sudo docker compose restart` (توقف تمیز تا ۶۰ ثانیه فرصت دارد).
- **به‌روزرسانی Besu:** فقط با تصمیم هماهنگ همهٔ ولیدیتورها؛ نسخهٔ `SUR_BESU_TAG` را عوض کنید و `docker compose up -d`.
- **تعویض کلید نود:** برای ولیدیتور `Active` دو مرحله‌ای است (`proposeOperator` توسط مالک، سپس تأیید Verifier بعد از بررسی نود جدید). نود جدید باید پیش از این بالا و همگام باشد.
- **فایل‌های حساس:** `node.key` و `.env` هرگز در Git، ایمیل یا چت نمی‌آیند.
