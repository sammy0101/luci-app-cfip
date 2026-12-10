#!/bin/sh
set -eu

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP_TEST_DIR="/tmp/cfip_test.$$"
mkdir -p "$TMP_TEST_DIR/bin" "$TMP_TEST_DIR/run" "$TMP_TEST_DIR/etc"

cleanup() {
	rm -rf "$TMP_TEST_DIR"
}
trap cleanup EXIT INT TERM

# Create lightweight OpenWrt UCI/jshn/jsonfilter mocks for host CI testing
cat > "$TMP_TEST_DIR/bin/uci" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-q" ] && shift
cmd="${1:-}"; shift || true
arg="${1:-}"; shift || true
if [ "$cmd" = "get" ] && [ -f "${MOCK_UCI_FILE:-}" ]; then
	key="${arg#cfip.main.}"
	awk -F'=' -v k="$key" '$1 == k {
		v = substr($0, length(k) + 2)
		gsub(/\\n/, "\n", v)
		print v
	}' "$MOCK_UCI_FILE"
elif [ "$cmd" = "set" ] && [ -n "${MOCK_UCI_FILE:-}" ]; then
	key="${arg%%=*}"
	val="${arg#*=}"
	key="${key#cfip.main.}"
	esc="$(printf '%s' "$val" | awk '{ gsub(/\r/,""); printf "%s%s", (NR>1?"\\n":""), $0 }')"
	tmp="${MOCK_UCI_FILE}.tmp.$$"
	touch "$MOCK_UCI_FILE"
	awk -F'=' -v k="$key" '$1 != k' "$MOCK_UCI_FILE" > "$tmp"
	printf '%s=%s\n' "$key" "$esc" >> "$tmp"
	mv "$tmp" "$MOCK_UCI_FILE"
elif [ "$cmd" = "commit" ]; then
	exit 0
fi
EOF
chmod +x "$TMP_TEST_DIR/bin/uci"

cat > "$TMP_TEST_DIR/bin/jsonfilter" <<'EOF'
#!/bin/sh
file=""
expr=""
while [ $# -gt 0 ]; do
	case "$1" in
		-i) file="$2"; shift 2 ;;
		-e) expr="$2"; shift 2 ;;
		*) shift ;;
	esac
done
node -e '
const fs = require("fs");
const raw = process.argv[1] ? fs.readFileSync(process.argv[1], "utf8") : fs.readFileSync(0, "utf8");
const obj = JSON.parse(raw);
const path = process.argv[2].replace(/^@\./, "").split(".");
let cur = obj;
for (const p of path) { if (cur && p in cur) cur = cur[p]; else process.exit(1); }
if (typeof cur === "object") console.log(JSON.stringify(cur));
else console.log(String(cur));
' "$file" "$expr"
EOF
chmod +x "$TMP_TEST_DIR/bin/jsonfilter"

mkdir -p "$TMP_TEST_DIR/libubox"
cat > "$TMP_TEST_DIR/libubox/jshn.sh" <<'EOF'
_JSHN_FILE=""
json_init() {
	_JSHN_FILE="/tmp/jshn_mock.$$.js"
	echo "const root = {}; const stack = [root];" > "$_JSHN_FILE"
}
json_add_string() {
	node -e 'console.log("stack[stack.length-1]["+JSON.stringify(process.argv[1])+"]="+JSON.stringify(process.argv[2])+";")' "$1" "$2" >> "$_JSHN_FILE"
}
json_add_int() {
	node -e 'console.log("stack[stack.length-1]["+JSON.stringify(process.argv[1])+"]="+Number(process.argv[2])+";")' "$1" "$2" >> "$_JSHN_FILE"
}
json_add_boolean() {
	node -e 'console.log("stack[stack.length-1]["+JSON.stringify(process.argv[1])+"]="+(process.argv[2]==="1"?"true":"false")+";")' "$1" "$2" >> "$_JSHN_FILE"
}
json_add_array() {
	node -e 'console.log("{ const a=[]; stack[stack.length-1]["+JSON.stringify(process.argv[1])+"]=a; stack.push(a); }")' "$1" >> "$_JSHN_FILE"
}
json_close_array() {
	echo "stack.pop();" >> "$_JSHN_FILE"
}
json_add_object() {
	node -e 'console.log("{ const o={}; if(Array.isArray(stack[stack.length-1])) stack[stack.length-1].push(o); else stack[stack.length-1]["+JSON.stringify(process.argv[1])+"]=o; stack.push(o); }")' "$1" >> "$_JSHN_FILE"
}
json_close_object() {
	echo "stack.pop();" >> "$_JSHN_FILE"
}
json_dump() {
	echo "console.log(JSON.stringify(root));" >> "$_JSHN_FILE"
	node "$_JSHN_FILE"
	rm -f "$_JSHN_FILE"
}
EOF

export PATH="$TMP_TEST_DIR/bin:$PATH"
export CFIP_RUN_DIR="$TMP_TEST_DIR/run"
export CFIP_LOG_FILE="$TMP_TEST_DIR/cfip.log"
export CFIP_LOCK_DIR="$TMP_TEST_DIR/cfip.lock"
export MOCK_UCI_FILE="$TMP_TEST_DIR/uci.kv"

sed "s|/usr/share/libubox/jshn.sh|$TMP_TEST_DIR/libubox/jshn.sh|g" "$REPO_ROOT/root/usr/libexec/cfip/common.sh" > "$TMP_TEST_DIR/common.sh"
sed "s|/usr/share/libubox/jshn.sh|$TMP_TEST_DIR/libubox/jshn.sh|g" "$REPO_ROOT/root/usr/libexec/cfip/probe.sh" > "$TMP_TEST_DIR/probe.sh"
sed "s|/usr/share/libubox/jshn.sh|$TMP_TEST_DIR/libubox/jshn.sh|g" "$REPO_ROOT/root/usr/libexec/cfip/gh_sync.sh" > "$TMP_TEST_DIR/gh_sync.sh"
cp "$REPO_ROOT/root/usr/libexec/cfip/sources.sh" "$TMP_TEST_DIR/sources.sh"

# shellcheck disable=SC1091
. "$TMP_TEST_DIR/common.sh"
# shellcheck disable=SC1091
. "$TMP_TEST_DIR/sources.sh"
# shellcheck disable=SC1091
. "$TMP_TEST_DIR/probe.sh"
# shellcheck disable=SC1091
. "$TMP_TEST_DIR/gh_sync.sh"

# Test 1: Mixed source auto-detection & deduplication
cat > "$TMP_TEST_DIR/bin/curl" <<'EOF'
#!/bin/sh
out=""
prev=""
for arg in "$@"; do
	case "$prev" in -o) out="$arg" ;; esac
	prev="$arg"
done
printf '1.0.0.1:443#SG\n104.16.0.0/13\n[2606:4700::1]:443#US\n' > "$out"
EOF
chmod +x "$TMP_TEST_DIR/bin/curl"

printf 'include_cf_v4=0\ninclude_cf_v6=0\ncustom_ips=# comment\\n1.1.1.1:443#HK\\n1.1.1.1\\n104.16.0.0/13 # cf\\nhttps://example.com/list.txt # sub\\nbad_entry\n' > "$MOCK_UCI_FILE"
SRC_OUT="$TMP_TEST_DIR/src.txt"
if ! cfip_collect_sources "$SRC_OUT"; then
	echo "FAIL Test 1: cfip_collect_sources returned non-zero"
	exit 1
fi
LINE_COUNT="$(wc -l < "$SRC_OUT" | tr -d ' ')"
if [ "$LINE_COUNT" != "4" ]; then
	echo "FAIL Test 1: expected 4 unique sources, got $LINE_COUNT"
	exit 1
fi
echo "PASS Test 1: mixed source auto-detection (IP:PORT, IPv6, CIDR, URL) & deduplication"

# Test 2: Token redaction in logs
export CFIP_SECRET_TOKEN="super_secret_token_999"
cfip_log INFO "Uploading with token super_secret_token_999 and github_pat_ABC123XYZ"
if grep -q "super_secret_token_999" "$CFIP_LOG_FILE" || grep -q "github_pat_ABC123XYZ" "$CFIP_LOG_FILE"; then
	echo "FAIL Test 2: secret leaked in log!"
	exit 1
fi
echo "PASS Test 2: token redaction"

# Test 3: Circuit breaker
EXISTING_OUT="$TMP_TEST_DIR/best_ips.txt"
echo "1.1.1.1" > "$EXISTING_OUT"
EMPTY_CSV="$TMP_TEST_DIR/empty.csv"
echo "IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區" > "$EMPTY_CSV"
if cfip_format_results "$EMPTY_CSV" 10 "ip_only" "$TMP_TEST_DIR/new.txt" "$TMP_TEST_DIR/new.json"; then
	echo "FAIL Test 3: empty CSV should trigger circuit breaker failure"
	exit 1
fi
echo "PASS Test 3: circuit breaker protects existing output"

# Test 4: Pure AWK Shell Sort (descending speed, ascending latency tie-break)
VALID_CSV="$TMP_TEST_DIR/valid.csv"
cat > "$VALID_CSV" <<'EOF'
IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地区码
172.64.78.107,4,4,0.00%,217.12,9.34,DUB
172.64.78.141,4,4,0.00%,231.46,25.93,DUB
172.64.78.30,4,4,0.00%,263.97,40.61,SIN
172.64.78.208,4,4,0.00%,173.46,22.59,LAX
172.64.78.31,4,4,0.00%,190.00,40.61,SIN
EOF
if ! cfip_format_results "$VALID_CSV" 5 "ip_comment" "$TMP_TEST_DIR/fmt.txt" "$TMP_TEST_DIR/fmt.json" 1; then
	echo "FAIL Test 4: cfip_format_results failed on valid CSV"
	exit 1
fi
FIRST_LINE="$(head -n 1 "$TMP_TEST_DIR/fmt.txt")"
if [ "$FIRST_LINE" != "172.64.78.31#SIN(新加坡):190ms | 40.61 MB/s" ]; then
	echo "FAIL Test 4: expected 172.64.78.31 ranked 1st, got: $FIRST_LINE"
	exit 1
fi
echo "PASS Test 4: pure AWK Shell Sort strict speed descending sort & tie-breaking"

# Test 5: /24 subnet expansion & deduplicated CSV merge
EXP_IN="$TMP_TEST_DIR/exp_in.csv"
cat > "$EXP_IN" <<'EOF'
IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地区码
103.31.4.213,4,4,0.00%,217.17,12.51,ORD
103.31.4.99,4,4,0.00%,220.00,10.00,ORD
172.65.90.30,4,4,0.00%,263.97,40.61,SIN
EOF
EXP_OUT="$TMP_TEST_DIR/exp_ips.txt"
cfip_expand_subnets_24 "$EXP_IN" "$EXP_OUT" 0
if [ "$(wc -l < "$EXP_OUT" | tr -d ' ')" != "508" ]; then
	echo "FAIL Test 5: expected 508 expanded IPs for two /24 subnets"
	exit 1
fi
echo "PASS Test 5: /24 subnet expansion & deduplication"

# Test 6: Pass 2 and Pass 3 merge (replaces TCP ping latency/colo with Pass 2 true HTTP latency/colo)
PASS2_RAW="$TMP_TEST_DIR/p2_raw.csv"
cat > "$PASS2_RAW" <<'EOF'
IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區
172.64.78.10,4,4,0.00%,148.50,0.00,NRT
172.64.78.20,4,4,0.00%,152.00,0.00,KIX
EOF
PASS3_RAW="$TMP_TEST_DIR/p3_raw.csv"
cat > "$PASS3_RAW" <<'EOF'
IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區
172.64.78.10,4,4,0.00%,88.00,42.50,N/A
172.64.78.20,4,4,0.00%,92.00,31.20,N/A
EOF
MERGED_OUT="$TMP_TEST_DIR/p2_p3_merged.csv"
cfip_merge_pass2_pass3 "$PASS2_RAW" "$PASS3_RAW" "$MERGED_OUT"
LINE1="$(sed -n '2p' "$MERGED_OUT")"
if [ "$LINE1" != "172.64.78.10,4,4,0.00%,148.50,42.50,NRT" ]; then
	echo "FAIL Test 6: expected merged row to have Pass 2 HTTP latency (148.50) + Pass 3 download speed (42.50) + colo (NRT), got: $LINE1"
	cat "$MERGED_OUT"
	exit 1
fi
echo "PASS Test 6: Pass 2 HTTP latency/colo + Pass 3 download speed seamless merge"

# Test 7: Full 3-Pass Pipeline Execution & Zero-Worker-Hit verification
THREE_PASS_LOG="$TMP_TEST_DIR/3pass_calls.log"
: > "$THREE_PASS_LOG"
export THREE_PASS_LOG

cat > "$TMP_TEST_DIR/bin/curl" <<'EOF'
#!/bin/sh
printf '101'
EOF
chmod +x "$TMP_TEST_DIR/bin/curl"

MOCK_3PASS_CFST="$TMP_TEST_DIR/bin/mock_3pass_cfst"
cat > "$MOCK_3PASS_CFST" <<'EOF'
#!/bin/sh
out=""
url=""
dd="0"
httping="0"
prev=""
for arg in "$@"; do
	case "$prev" in
		-o) out="$arg" ;;
		-url) url="$arg" ;;
	esac
	[ "$arg" = "-dd" ] && dd="1"
	[ "$arg" = "-httping" ] && httping="1"
	prev="$arg"
done
printf '%s|%s|%s\n' "$dd" "$httping" "$url" >> "$THREE_PASS_LOG"
if [ "$url" = "https://speed.cloudflare.com/__down?bytes=0" ]; then
	cat > "$out" <<'CSV'
IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區
172.64.78.10,4,4,0.00%,150.00,0.00,NRT
172.64.78.20,4,4,0.00%,160.00,0.00,KIX
CSV
else
	cat > "$out" <<'CSV'
IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區
172.64.78.10,4,4,0.00%,90.00,38.50,N/A
172.64.78.20,4,4,0.00%,95.00,29.80,N/A
CSV
fi
EOF
chmod +x "$MOCK_3PASS_CFST"

WORKER_URL="https://speed.myworker.com/cfip-secret/200mb.bin"
cat > "$MOCK_UCI_FILE" <<EOF
probe_mode=cfst
cfst_bin=${MOCK_3PASS_CFST}
direct_connect=0
auto_expand_24=1
pass2_delay=0
httping=1
colo_mode=blacklist
cfcolo=HKG,MFM
auto_switch_speed_url=0
speed_url_preset=${WORKER_URL}
verify_domain=https://ws.example.com/ws
verify_ws=1
filter_zero_speed=1
top_n=10
output_format=ip_comment
EOF

SRC_T7="$TMP_TEST_DIR/src_t7.txt"
printf '172.64.78.0/24\n' > "$SRC_T7"
if ! cfip_run_probe "$SRC_T7" "$TMP_TEST_DIR/t7_out.txt" "$TMP_TEST_DIR/t7_out.json"; then
	echo "FAIL Test 7: cfip_run_probe 3-pass execution failed"
	cat "$CFIP_LOG_FILE"
	exit 1
fi

CALL1="$(sed -n '1p' "$THREE_PASS_LOG")"
CALL2="$(sed -n '2p' "$THREE_PASS_LOG")"
CALL3="$(sed -n '3p' "$THREE_PASS_LOG")"

if [ "$CALL1" != "1|1|https://speed.cloudflare.com/__down?bytes=0" ]; then
	echo "FAIL Test 7: Pass 1 should query official 0-byte trace, got: $CALL1"
	exit 1
fi
if [ "$CALL2" != "1|1|https://speed.cloudflare.com/__down?bytes=0" ]; then
	echo "FAIL Test 7: Pass 2 /24 HTTPing should query official 0-byte trace, got: $CALL2"
	exit 1
fi
if [ "$CALL3" != "0|0|${WORKER_URL}" ]; then
	echo "FAIL Test 7: Pass 3 should be download-only on worker URL with httping=0, got: $CALL3"
	exit 1
fi

FINAL_TXT="$(head -n 1 "$TMP_TEST_DIR/t7_out.txt")"
if [ "$FINAL_TXT" != "172.64.78.10#NRT(東京):150ms | 38.50 MB/s" ]; then
	echo "FAIL Test 7: expected final output to have Pass 2 HTTP latency (150ms) + Pass 3 speed (38.50 MB/s) + NRT(東京), got: $FINAL_TXT"
	cat "$TMP_TEST_DIR/t7_out.txt"
	exit 1
fi
echo "PASS Test 7: full 3-Pass pipeline verified (Pass 1 & 2 on CF 0-byte trace, Pass 3 download-only on Worker, accurate HTTP latency merged)"
