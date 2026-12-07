#!/usr/bin/env bash
# بررسی سلامت نود سور (شبکهٔ آزمایشی 2620). فقط می‌خواند؛ چیزی را تغییر نمی‌دهد.
# اجرا روی خود سرور نود:   bash /opt/sur/check.sh
set -u
RPC="${SUR_RPC_URL:-http://127.0.0.1:8545}"
EXPECT_CHAIN_ID="0xa3c"
EXPECT_GENESIS_HASH="0xd989e65d44c8038fcf72e4e070bf02b672c0f4593710c05c4bd184482cca2bac"

rpc() { # rpc <method> [<params-json-array-body>]
  curl -s --max-time 5 -X POST -H 'Content-Type: application/json' \
    --data "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"$1\",\"params\":[${2:-}]}" "$RPC"
}
field() { # field <name>   (از ورودی استاندارد، مقدار رشته‌ای اولین «name»)
  grep -o "\"$1\":\"[^\"]*\"" | head -1 | cut -d'"' -f4
}
ok()   { printf '  [ok]   %s\n' "$1"; }
bad()  { printf '  [خطا]  %s\n' "$1"; FAILED=1; }
info() { printf '  [info] %s\n' "$1"; }
FAILED=0

echo "نود: $RPC"
cid=$(rpc eth_chainId | field result)
if [ -z "$cid" ]; then bad "RPC جواب نمی‌دهد (نود بالا نیست؟  sudo docker logs --tail 50 sur-validator)"; exit 1; fi
[ "$cid" = "$EXPECT_CHAIN_ID" ] && ok "chain id = $cid (2620)" || bad "chain id = $cid؛ باید $EXPECT_CHAIN_ID باشد"

g=$(rpc eth_getBlockByNumber '"0x0",false' | field hash)
[ "$g" = "$EXPECT_GENESIS_HASH" ] && ok "هش بلوک صفر درست است" || bad "هش بلوک صفر = $g؛ باید $EXPECT_GENESIS_HASH باشد (genesis.json اشتباه یا داده از شبکهٔ قبلی)"

peers=$(rpc net_peerCount | field result)
pc=$((peers))
[ "$pc" -gt 0 ] && ok "تعداد همتا: $pc" || bad "هیچ همتایی نیست (بوت‌نود/فایروال/IP؟)"

h1=$(rpc eth_blockNumber | field result); sleep 7; h2=$(rpc eth_blockNumber | field result)
info "ارتفاع بلوک: $((h1)) ← $((h2)) (هر ۳ ثانیه یک بلوک)"
[ $((h2)) -gt $((h1)) ] && ok "بلوک‌ها بالا می‌روند" || bad "ارتفاع ثابت است (همگام‌سازی نشده یا همتا ندارد)"

sync=$(rpc eth_syncing)
echo "$sync" | grep -q '"result":false' && ok "همگام است" || info "هنوز همگام‌سازی می‌کند: $sync"

echo "ولیدیتورهای فعال (آدرس اپراتور):"
rpc qbft_getValidatorsByBlockNumber '"latest"' | grep -o '0x[0-9a-fA-F]\{40\}' | sed 's/^/    /'

enode=$(rpc admin_nodeInfo | field enode)
[ -n "$enode" ] && info "enode این نود: $enode"

[ "$FAILED" -eq 0 ] && echo "نتیجه: همه‌چیز درست است." || { echo "نتیجه: مشکل دارد (بالا را ببینید)."; exit 1; }
