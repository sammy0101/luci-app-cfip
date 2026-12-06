#!/bin/sh

CFIP_OFFICIAL_V4_URL="https://www.cloudflare.com/ips-v4"
CFIP_OFFICIAL_V6_URL="https://www.cloudflare.com/ips-v6"

CFIP_BUILTIN_V4="173.245.48.0/20
103.21.244.0/22
103.22.200.0/22
103.31.4.0/22
141.101.64.0/18
108.162.192.0/18
190.93.240.0/20
188.114.96.0/20
197.234.240.0/22
198.41.128.0/17
162.158.0.0/15
104.16.0.0/13
104.24.0.0/14
172.64.0.0/13
131.0.72.0/22"

CFIP_BUILTIN_V6="2400:cb00::/32
2606:4700::/32
2803:f800::/32
2405:b500::/32
2405:8100::/32
2a06:98c0::/29
2c0f:f248::/32"

cfip_normalize_ip_lines() {
	awk '
	{
		gsub(/\r/, "", $0)
		sub(/#.*/, "", $0)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
		if ($0 == "") next
		split($0, parts, /[[:space:],]+/)
		cand = parts[1]
		if (cand ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}(\/[0-9]{1,2})?$/ || cand ~ /^[0-9A-Fa-f:]+(\/[0-9]{1,3})?$/) {
			if (!(cand in seen)) {
				seen[cand] = 1
				print cand
			}
		}
	}'
}

cfip_fetch_official_list() {
	local url="$1"
	local fallback_text="$2"
	local target_file="$3"
	local label="$4"
	local tmp_dl="${target_file}.off.$$"
	local tmp_norm="${target_file}.norm.$$"

	if curl -fsSL --connect-timeout 5 --max-time 12 "$url" -o "$tmp_dl" 2>/dev/null; then
		cfip_normalize_ip_lines < "$tmp_dl" > "$tmp_norm"
		local n
		n="$(wc -l < "$tmp_norm" 2>/dev/null || echo 0)"
		if [ "$n" -ge 3 ]; then
			cat "$tmp_norm" >> "$target_file"
			cfip_log INFO "Synced official $label list from $url ($n CIDRs)"
			rm -f "$tmp_dl" "$tmp_norm"
			return 0
		fi
	fi

	rm -f "$tmp_dl" "$tmp_norm"
	printf '%s\n' "$fallback_text" >> "$target_file"
	cfip_log WARN "Failed to fetch live $label list ($url); using built-in fallback"
	return 0
}

cfip_collect_sources() {
	local out_file="$1"
	local raw_file="${out_file}.raw.$$"
	local include_v4 include_v6 custom_ips source_urls url tmp_dl

	: > "$raw_file"

	include_v4="$(cfip_uci_get include_cf_v4 '1')"
	include_v6="$(cfip_uci_get include_cf_v6 '0')"
	custom_ips="$(cfip_uci_get custom_ips '')"
	source_urls="$(cfip_uci_get_list source_urls)"

	if [ "$include_v4" = "1" ]; then
		cfip_fetch_official_list "$CFIP_OFFICIAL_V4_URL" "$CFIP_BUILTIN_V4" "$raw_file" "Cloudflare IPv4"
	fi

	if [ "$include_v6" = "1" ]; then
		cfip_fetch_official_list "$CFIP_OFFICIAL_V6_URL" "$CFIP_BUILTIN_V6" "$raw_file" "Cloudflare IPv6"
	fi

	if [ -n "$custom_ips" ]; then
		printf '%s\n' "$custom_ips" >> "$raw_file"
	fi

	if [ -n "$source_urls" ]; then
		for url in $source_urls; do
			case "$url" in
				http://*|https://*)
					tmp_dl="${out_file}.dl.$$"
					if curl -fsSL --connect-timeout 10 --max-time 25 "$url" -o "$tmp_dl" 2>/dev/null; then
						cat "$tmp_dl" >> "$raw_file"
						printf '\n' >> "$raw_file"
						cfip_log INFO "Fetched remote IP source: $url"
					else
						cfip_log WARN "Failed to fetch remote IP source: $url"
					fi
					rm -f "$tmp_dl"
					;;
				*)
					cfip_log WARN "Ignored invalid source URL scheme: $url"
					;;
			esac
		done
	fi

	cfip_normalize_ip_lines < "$raw_file" > "$out_file"
	rm -f "$raw_file"

	local count
	count="$(wc -l < "$out_file" 2>/dev/null || echo 0)"
	cfip_log INFO "Collected $count unique IP/CIDR source entries"
	[ "$count" -gt 0 ]
}
