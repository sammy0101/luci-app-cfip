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
# Minimal mock reading/writing key=value file at $MOCK_UCI_FILE (supports escaped \n for multiline values)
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
# Minimal jsonfilter mock using node for host test runner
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

# Patch jshn path dynamically in sourced test script copies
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

# Test 1: Mixed source auto-detection (IP, IP:PORT#note, [IPv6]:PORT, CIDR, URL) & deduplication
cat > "$TMP_TEST_DIR/bin/curl" <<'EOF'
#!/bin/sh
out=""
prev=""
for arg in "$@"; do
	case "$prev" in
		-o) out="$arg" ;;
	esac
	prev="$arg"
done
printf '1.0.0.1:443#SG\n104.16.0.0/13\n[2606:4700::1]:443#US\n' > "$out"
EOF
chmod +x "$TMP_TEST_DIR/bin/curl"

printf 'include_cf_v4=0\ninclude_cf_v6=0\ncustom_ips=# comment\\n1.1.1.1:443#HK\\n1.1.1.1\\n104.16.0.0/13 # cf\\nhttps://example.com/list.txt # sub\\nbad_entry\n' > "$MOCK_UCI_FILE"
SRC_OUT="$TMP_TEST_DIR/src.txt"
if ! cfip_collect_sources "$SRC_OUT"; then
	echo "FAIL Test 1: cfip_collect_sources returned non-zero"
	cat "$CFIP_LOG_FILE" || true
	exit 1
fi
LINE_COUNT="$(wc -l < "$SRC_OUT" | tr -d ' ')"
if [ "$LINE_COUNT" != "4" ]; then
	echo "FAIL Test 1: expected 4 unique sources, got $LINE_COUNT"
	cat "$SRC_OUT"
	exit 1
fi
echo "PASS Test 1: mixed source auto-detection (IP:PORT, IPv6, CIDR, URL) & deduplication"

# Test 2: Token redaction in logs
export CFIP_SECRET_TOKEN="super_secret_token_999"
cfip_log INFO "Uploading with token super_secret_token_999 and github_pat_ABC123XYZ"
if grep -q "super_secret_token_999" "$CFIP_LOG_FILE" || grep -q "github_pat_ABC123XYZ" "$CFIP_LOG_FILE"; then
	echo "FAIL Test 2: secret leaked in log!"
	cat "$CFIP_LOG_FILE"
	exit 1
fi
echo "PASS Test 2: token redaction"

# Test 3: Circuit breaker (empty CSV must return non-zero and preserve existing output)
EXISTING_OUT="$TMP_TEST_DIR/best_ips.txt"
echo "1.1.1.1" > "$EXISTING_OUT"
EMPTY_CSV="$TMP_TEST_DIR/empty.csv"
echo "IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區" > "$EMPTY_CSV"
if cfip_format_results "$EMPTY_CSV" 10 "ip_only" "$TMP_TEST_DIR/new.txt" "$TMP_TEST_DIR/new.json"; then
	echo "FAIL Test 3: empty CSV should trigger circuit breaker failure"
	exit 1
fi
if [ "$(cat "$EXISTING_OUT")" != "1.1.1.1" ]; then
	echo "FAIL Test 3: existing output was modified"
	exit 1
fi
echo "PASS Test 3: circuit breaker protects existing output"

# Test 4: GitHub Sync skips unchanged content and uploads valid JSON on change
cat > "$TMP_TEST_DIR/bin/curl" <<'EOF'
#!/bin/sh
out=""
method="GET"
data_file=""
prev=""
for arg in "$@"; do
	case "$prev" in
		-o) out="$arg" ;;
		-X) method="$arg" ;;
		--data-binary) data_file="${arg#@}" ;;
	esac
	prev="$arg"
done
if [ "$method" = "GET" ]; then
	b64="$(printf '1.1.1.1\n' | base64 | tr -d '\r\n')"
	printf '{"sha":"abc1234","content":"%s"}\n' "$b64" > "$out"
	printf '200'
else
	if ! node -e 'const o=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!o.content||!o.sha||!o.branch) process.exit(1);' "$data_file"; then
		printf '{"message":"invalid payload"}\n' > "$out"
		printf '400'
		exit 0
	fi
	printf '{"commit":{"sha":"deadbeef12345"}}\n' > "$out"
	printf '201'
fi
EOF
chmod +x "$TMP_TEST_DIR/bin/curl"

cat > "$MOCK_UCI_FILE" <<EOF
github_enabled=1
github_repo=owner/repo
github_branch=main
github_path=best_ips.txt
github_token=github_pat_TEST123456
skip_unchanged=1
EOF

set +e
cfip_sync_github "$EXISTING_OUT"
RC=$?
set -e
if [ "$RC" != "2" ]; then
	echo "FAIL Test 4a: expected skip_unchanged return code 2, got $RC"
	exit 1
fi

echo "1.0.0.1" > "$EXISTING_OUT"
set +e
cfip_sync_github "$EXISTING_OUT"
RC=$?
set -e
if [ "$RC" != "0" ]; then
	echo "FAIL Test 4b: expected upload return code 0, got $RC"
	exit 1
fi
echo "PASS Test 4: GitHub sync sha check, skip unchanged, and PUT upload"

# Test 5: Strict in-memory AWK Shell Sort (descending speed, ascending latency tie-break)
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
	echo "FAIL Test 5: cfip_format_results failed on valid CSV"
	exit 1
fi
FIRST_LINE="$(head -n 1 "$TMP_TEST_DIR/fmt.txt")"
if [ "$FIRST_LINE" != "172.64.78.31#SIN(新加坡):190ms | 40.61 MB/s" ]; then
	echo "FAIL Test 5: expected 172.64.78.31 (40.61 MB/s, 190ms) ranked 1st, got: $FIRST_LINE"
	cat "$TMP_TEST_DIR/fmt.txt"
	exit 1
fi
SECOND_LINE="$(sed -n '2p' "$TMP_TEST_DIR/fmt.txt")"
if [ "$SECOND_LINE" != "172.64.78.30#SIN(新加坡):264ms | 40.61 MB/s" ]; then
	echo "FAIL Test 5: expected 172.64.78.30 (40.61 MB/s, 264ms) ranked 2nd, got: $SECOND_LINE"
	cat "$TMP_TEST_DIR/fmt.txt"
	exit 1
fi
THIRD_LINE="$(sed -n '3p' "$TMP_TEST_DIR/fmt.txt")"
if [ "$THIRD_LINE" != "172.64.78.141#DUB(都柏林):231ms | 25.93 MB/s" ]; then
	echo "FAIL Test 5: expected 172.64.78.141 ranked 3rd, got: $THIRD_LINE"
	cat "$TMP_TEST_DIR/fmt.txt"
	exit 1
fi
LAST_LINE="$(sed -n '5p' "$TMP_TEST_DIR/fmt.txt")"
if [ "$LAST_LINE" != "172.64.78.107#DUB(都柏林):217ms | 9.34 MB/s" ]; then
	echo "FAIL Test 5: expected lowest speed 9.34 MB/s ranked 5th, got: $LAST_LINE"
	cat "$TMP_TEST_DIR/fmt.txt"
	exit 1
fi
echo
