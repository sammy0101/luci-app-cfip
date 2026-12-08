#!/bin/sh

cfip_sanitize_cfcolo() {
	printf '%s' "$1" | awk '{ s = toupper($0); gsub(/[^A-Z,]/, "", s); gsub(/,,*/, ",", s); gsub(/^,|,$/, "", s); printf "%s", s }'
}

cfip_sample_candidates_from_sources() {
	local source_file="$1"
	local sample_file="$2"
	local max_samples="${3:-64}"

	awk -v max_n="$max_samples" '
	BEGIN {
		srand()
	}
	function ip2int(ip,    a, n) {
		n = split(ip, a, ".")
		if (n != 4) return -1
		for (i = 1; i <= 4; i++) {
			if (a[i] < 0 || a[i] > 255) return -1
		}
		return ((a[1] * 256 + a[2]) * 256 + a[3]) * 256 + a[4]
	}
	function int2ip(v,    b1, b2, b3, b4) {
		b4 = v % 256; v = int(v / 256)
		b3 = v % 256; v = int(v / 256)
		b2 = v % 256; v = int(v / 256)
		b1 = v % 256
		return b1 "." b2 "." b3 "." b4
	}
	{
		line = $0
		if (index(line, ":") > 0) {
			if (index(line, "/") == 0 && !(line in seen)) {
				seen[line] = 1
				list[++cnt] = line
			}
			next
		}
		if (index(line, "/") == 0) {
			if (!(line in seen)) {
				seen[line] = 1
				list[++cnt] = line
			}
			next
		}
		split(line, parts, "/")
		base = ip2int(parts[1])
		prefix = parts[2] + 0
		if (base < 0 || prefix < 8 || prefix > 32) next
		host_bits = 32 - prefix
		span = 1
		for (i = 0; i < host_bits; i++) span = span * 2
		net_start = int(base / span) * span
		picks = (span > 16) ? 6 : span
		for (k = 0; k < picks; k++) {
			offset = (span > 4) ? (1 + int(rand() * (span - 2))) : k
			cand = int2ip(net_start + offset)
			if (!(cand in seen)) {
				seen[cand] = 1
				list[++cnt] = cand
			}
		}
	}
	END {
		limit = (cnt < max_n) ? cnt : max_n
		for (i = 1; i <= limit; i++) {
			print list[i]
		}
	}' "$source_file" > "$sample_file"
}

cfip_pre_expand_saved_24() {
	local source_file="$1"
	local out_file="$2"
	local max_nets="${3:-0}"

	awk -v max_n="$max_nets" '
	{
		line = $0
		if (line ~ /^([0-9]{1,3}\.){3}0\/24$/) {
			if (max_n <= 0 || net_cnt < max_n) {
				net_cnt++
				split(line, a, "/")
				split(a[1], o, ".")
				net = o[1] "." o[2] "." o[3]
				for (h = 1; h <= 254; h++) {
					print net "." h
				}
				next
			}
		}
		print line
	}' "$source_file" > "$out_file"
}

cfip_dedup_by_24() {
	local csv_file="$1"
	local out_csv="${csv_file}.d24.$$"

	awk -F',' '
	NR == 1 { print; next }
	{
		gsub(/\r/, "", $0)
		ip = $1; gsub(/^[[:space:]]+|[[:space:]]+$/, "", ip)
		if (ip == "") next
		if (ip ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/) {
			split(ip, o, ".")
			net = o[1] "." o[2] "." o[3]
			if (net in seen) next
			seen[net] = 1
		} else {
			if (ip in seen) next
			seen[ip] = 1
		}
		print
	}' "$csv_file" > "$out_csv"
	mv "$out_csv" "$csv_file"
}

cfip_probe_cfst() {
	local source_file="$1"
	local raw_csv="$2"
	local cfst_bin="$3"
	local threads="$4"
	local min_latency="$5"
	local max_latency="$6"
	local min_speed="$7"
	local speed_url="$8"
	local top_n="$9"
	local httping="${10:-0}"
	local cfcolo="${11:-}"
	local has_verify="${12:-0}"
	local disable_dl="${13:-0}"
	local test_dn cfst_log cfst_rc last_line

	cfcolo="$(cfip_sanitize_cfcolo "$cfcolo")"
	if [ -n "$cfcolo" ]; then
		httping="1"
	fi

	set -- -f "$source_file" -n "$threads" -tl "$max_latency" -url "$speed_url" -o "$raw_csv"
	if [ "${min_latency:-0}" -gt 0 ] 2>/dev/null; then
		set -- "$@" -tll "$min_latency"
	fi

	if [ "$disable_dl" = "1" ]; then
		set -- "$@" -dd
		cfip_log INFO "Running CloudflareST (Pass 1 latency-only -dd): $cfst_bin -n $threads -tll $min_latency -tl $max_latency httping=$httping cfcolo=${cfcolo:-all} (direct=$CFIP_DIRECT_ACTIVE)"
	else
		if [ "$has_verify" = "1" ]; then
			test_dn=$((top_n * 2 + 20))
			[ "$test_dn" -lt 50 ] && test_dn=50
		else
			test_dn=$((top_n + 15))
			[ "$test_dn" -lt 25 ] && test_dn=25
		fi
		set -- "$@" -dn "$test_dn"
		if awk -v s="$min_speed" 'BEGIN{exit (s+0 > 0) ? 0 : 1}'; then
			set -- "$@" -sl "$min_speed"
		fi
		cfip_log INFO "Running CloudflareST: $cfst_bin -n $threads -tll $min_latency -tl $max_latency -dn $test_dn httping=$httping cfcolo=${cfcolo:-all} (direct=$CFIP_DIRECT_ACTIVE)"
	fi

	if [ "$httping" = "1" ]; then
		set -- "$@" -httping
		if [ -n "$cfcolo" ]; then
			set -- "$@" -cfcolo "$cfcolo"
		fi
	fi

	cfst_log="${raw_csv}.cfst_log.$$"
	"$cfst_bin" "$@" > "$cfst_log" 2>&1
	cfst_rc=$?

	if [ "$cfst_rc" -ne 0 ] || [ ! -s "$raw_csv" ]; then
		last_line="$(tr '\r' '\n' < "$cfst_log" 2>/dev/null | grep -v '^[[:space:]]*$' | tail -n 3 | tr '\n' ' ' | sed 's/[[:space:]][[:space:]]*/ /g')"
		cfip_log WARN "CloudflareST output (0 matches or error): ${last_line:-none}"
		rm -f "$cfst_log"
		return 1
	fi

	rm -f "$cfst_log"
	return 0
}

cfip_probe_curl() {
	local source_file="$1"
	local raw_csv="$2"
	local min_latency="$3"
	local max_latency="$4"
	local min_speed="$5"
	local speed_url="$6"
	local top_n="$7"
	local direct_connect="${8:-1}"
	local wan_dev="${9:-}"
	local cfcolo="${10:-}"
	local sample_file="${raw_csv}.samples.$$"
	local tmp_unsorted="${raw_csv}.unsorted.$$"
	local hdr_tmp="${raw_csv}.hdr.$$"
	local host curl_cmd real_curl

	cfcolo="$(cfip_sanitize_cfcolo "$cfcolo")"

	host="$(printf '%s' "$speed_url" | awk -F/ '{print $3}' | awk -F: '{print $1}')"
	if [ -z "$host" ]; then
		host="speed.cloudflare.com"
	fi

	curl_cmd="curl"
	real_curl="$(command -v curl 2>/dev/null || true)"
	if [ "$direct_connect" = "1" ] && [ -n "$real_curl" ] && ln -sf "$real_curl" "${CFIP_RUN_DIR}/cfip_curl" 2>/dev/null; then
		curl_cmd="${CFIP_RUN_DIR}/cfip_curl"
	fi

	cfip_sample_candidates_from_sources "$source_file" "$sample_file" 48
	: > "$tmp_unsorted"

	cfip_log INFO "Running built-in curl probe against $(wc -l < "$sample_file") candidates (host=$host, cfcolo=${cfcolo:-all}, direct=$direct_connect, wan=${wan_dev:-auto})"

	while IFS= read -r ip; do
		[ -z "$ip" ] && continue
		local resolve_ip="$ip"
		case "$ip" in
			*:*) resolve_ip="[$ip]" ;;
		esac

		: > "$hdr_tmp"
		set -- -sS -D "$hdr_tmp" -o /dev/null --connect-timeout 2 --max-time 5 \
			--resolve "${host}:443:${resolve_ip}" \
			-w '%{http_code} %{time_starttransfer} %{speed_download}'
		if [ "$direct_connect" = "1" ]; then
			set -- "$@" --noproxy '*'
			if [ -n "$wan_dev" ]; then
				set -- "$@" --interface "$wan_dev"
			fi
		fi

		local metrics ttfb_s speed_bps lat_ms speed_mbs
		metrics="$("$curl_cmd" "$@" "$speed_url" 2>/dev/null || true)"
		[ -z "$metrics" ] && metrics="000 9.999 0"

		local code ray_colo parsed_colo
		code="$(printf '%s' "$metrics" | awk '{print $1}')"
		ttfb_s="$(printf '%s' "$metrics" | awk '{print $2}')"
		speed_bps="$(printf '%s' "$metrics" | awk '{print $3}')"
		ray_colo="CURL"
		if [ -s "$hdr_tmp" ]; then
			parsed_colo="$(awk -F'-' 'tolower($0) ~ /^cf-ray:/ { gsub(/\r/, "", $NF); gsub(/[[:space:]]+/, "", $NF); print toupper($NF); exit }' "$hdr_tmp")"
			[ -n "$parsed_colo" ] && ray_colo="$parsed_colo"
		fi

		if [ -n "$cfcolo" ]; then
			case ",${cfcolo}," in
				*,"${ray_colo}",*) ;;
				*) continue ;;
			esac
		fi

		case "$code" in
			2*|3*|4*)
				lat_ms="$(awk -v t="$ttfb_s" 'BEGIN{printf "%.2f", t * 1000}')"
				speed_mbs="$(awk -v b="$speed_bps" 'BEGIN{printf "%.2f", b / 1048576}')"
				if awk -v l="$lat_ms" -v tll="$min_latency" -v ml="$max_latency" -v sp="$speed_mbs" -v ms="$min_speed" \
					'BEGIN{exit ((l + 0 >= tll + 0) && (l + 0 <= ml + 0) && (sp + 0 >= ms + 0)) ? 0 : 1}'; then
					printf '%s,1,1,0.00%%,%s,%s,%s\n' "$ip" "$lat_ms" "$speed_mbs" "$ray_colo" >> "$tmp_unsorted"
				fi
				;;
		esac
	done < "$sample_file"

	printf 'IP 地址,已发送,已接收,丢包率,平均延迟,下载速度(MB/s),地區\n' > "$raw_csv"
	if [ -s "$tmp_unsorted" ]; then
		awk -F',' '
		{
			n++
			ip[n] = $1; sent[n] = $2; recv[n] = $3; loss[n] = $4; lat[n] = $5 + 0; spd[n] = $6 + 0; colo[n] = $7
		}
		END {
			for (gap = int(n / 2); gap > 0; gap = int(gap / 2)) {
				for (i = gap + 1; i <= n; i++) {
					t_ip = ip[i]; t_sent = sent[i]; t_recv = recv[i]; t_loss = loss[i]; t_lat = lat[i]; t_spd = spd[i]; t_colo = colo[i]
					for (j = i; j > gap; j -= gap) {
						p_spd = spd[j - gap]; p_lat = lat[j - gap]
						if (p_spd < t_spd || (p_spd == t_spd && p_lat > t_lat)) {
							ip[j] = ip[j - gap]; sent[j] = sent[j - gap]; recv[j] = recv[j - gap]
							loss[j] = loss[j - gap]; lat[j] = lat[j - gap]; spd[j] = spd[j - gap]; colo[j] = colo[j - gap]
						} else {
							break
						}
					}
					ip[j] = t_ip; sent[j] = t_sent; recv[j] = t_recv; loss[j] = t_loss; lat[j] = t_lat; spd[j] = t_spd; colo[j] = t_colo
				}
			}
			for (k = 1; k <= n; k++) {
				printf "%s,%s,%s,%s,%.2f,%.2f,%s\n", ip[k], sent[k], recv[k], loss[k], lat[k], spd[k], colo[k]
			}
		}' "$tmp_unsorted" | head -n "$((top_n + 25))" >> "$raw_csv"
	fi

	rm -f "$sample_file" "$tmp_unsorted" "$hdr_tmp" "${CFIP_RUN_DIR}/cfip_curl"
	[ -s "$raw_csv" ]
}

cfip_verify_domain_csv() {
	local raw_csv="$1"
	local verify_url="$2"
	local verify_ws="${3:-1}"
	local top_n="${4:-10}"
	local direct_connect="${5:-1}"
	local wan_dev="${6:-}"
	local filter_zero="${7:-1}"
	local max_keep="${8:-0}"
	local max_checked="${9:-0}"

	verify_url="$(printf '%s' "$verify_url" | awk '{ gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print }')"
	[ -z "$verify_url" ] && return 0

	case "$verify_url" in
		http://*|https://*) ;;
		*) verify_url="https://${verify_url}" ;;
	esac

	local v_hostport v_host v_port
	v_hostport="$(printf '%s' "$verify_url" | awk -F/ '{print $3}')"
	v_host="${v_hostport%%:*}"
	if [ "$v_hostport" != "$v_host" ]; then
		v_port="${v_hostport#*:}"
	else
		case "$verify_url" in
			http://*) v_port="80" ;;
			*) v_port="443" ;;
		esac
	fi

	if [ -z "$v_host" ]; then
		cfip_log WARN "Invalid verify_domain URL ($verify_url); skipping domain verification"
		return 0
	fi

	local curl_cmd="curl"
	local real_curl
	real_curl="$(command -v curl 2>/dev/null || true)"
	if [ "$direct_connect" = "1" ] && [ -n "$real_curl" ] && ln -sf "$real_curl" "${CFIP_RUN_DIR}/cfip_curl" 2>/dev/null; then
		curl_cmd="${CFIP_RUN_DIR}/cfip_curl"
	fi

	local out_csv="${raw_csv}.verified.$$"
	local line_no=0 kept=0 checked=0 rejected=0
	local line ip spd resolve_ip code

	cfip_log INFO "Verifying candidates against custom domain: $verify_url (ws_upgrade=$verify_ws, filter_zero=$filter_zero)"

	while IFS= read -r line; do
		line_no=$((line_no + 1))
		if [ "$line_no" -eq 1 ]; then
			printf '%s\n' "$line" > "$out_csv"
			continue
		fi

		ip="$(printf '%s' "$line" | awk -F',' '{gsub(/\r|^[[:space:]]+|[[:space:]]+$/,"",$1); print $1}')"
		spd="$(printf '%s' "$line" | awk -F',' '{gsub(/\r|^[[:space:]]+|[[:space:]]+$/,"",$6); print $6}')"
		[ -z "$ip" ] && continue

		if [ "$filter_zero" = "1" ] && awk -v s="$spd" 'BEGIN{exit ((s+0) <= 0) ? 0 : 1}'; then
			continue
		fi

		if [ "$max_keep" -gt 0 ] 2>/dev/null && [ "$kept" -ge "$max_keep" ]; then
			break
		fi
		if [ "$max_checked" -gt 0 ] 2>/dev/null && [ "$checked" -ge "$max_checked" ]; then
			break
		fi

		resolve_ip="$ip"
		case "$ip" in
			*:*) resolve_ip="[$ip]" ;;
		esac

		set -- -sS -o /dev/null --connect-timeout 2 --max-time 3 \
			--resolve "${v_host}:${v_port}:${resolve_ip}" \
			-w '%{http_code}'
		if [ "$verify_ws" = "1" ]; then
			set -- "$@" --http1.1 \
				-H "Connection: Upgrade" \
				-H "Upgrade: websocket" \
				-H "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==" \
				-H "Sec-WebSocket-Version: 13"
		fi
		if [ "$direct_connect" = "1" ]; then
			set -- "$@" --noproxy '*'
			if [ -n "$wan_dev" ]; then
				set -- "$@" --interface "$wan_dev"
			fi
		fi

		checked=$((checked + 1))
		code="$("$curl_cmd" "$@" "$verify_url" 2>/dev/null || true)"
		code="$(printf '%s' "$code" | tr -cd '0-9' | cut -c1-3)"
		[ -z "$code" ] && code="000"

		case "$code" in
			101|2*|3*|400|404|405|426)
				printf '%s\n' "$line" >> "$out_csv"
				kept=$((kept + 1))
				;;
			*)
				rejected=$((rejected + 1))
				cfip_log WARN "Rejected $ip during domain/WS check (HTTP $code on $verify_url)"
				;;
		esac
	done < "$raw_csv"

	rm -f "${CFIP_RUN_DIR}/cfip_curl"
	mv "$out_csv" "$raw_csv"
	cfip_log INFO "Domain verification complete: checked=$checked, passed=$kept, rejected=$rejected (target_top=$top_n)"
	[ "$kept" -gt 0 ]
}

cfip_count_csv_rows() {
	local csv_file="$1"
	local filter_zero="${2:-1}"
	[ -s "$csv_file" ] || { echo 0; return 0; }
	awk -F',' -v fz="$filter_zero" '
	NR == 1 { next }
	{
		gsub(/\r/, "", $0)
		ip = $1; gsub(/^[[:space:]]+|[[:space:]]+$/, "", ip)
		if (ip == "") next
		spd = $6; gsub(/^[[:space:]]+|[[:space:]]+$/, "", spd)
		if (fz == "1" && (spd + 0) <= 0) next
		c++
	}
	END { print c + 0 }' "$csv_file"
}

cfip_expand_subnets_24() {
	local csv_file="$1"
	local out_file="$2"
	local max_nets="${3:-0}"

	awk -F',' -v max_n="$max_nets" '
	NR == 1 { next }
	{
		gsub(/\r/, "", $0)
		ip = $1
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", ip)
		if (ip ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/) {
			split(ip, o, ".")
			net = o[1] "." o[2] "." o[3]
			if (!(net in seen_net)) {
				if (max_n > 0 && net_cnt >= max_n) next
				seen_net[net] = 1
				net_cnt++
				for (h = 1; h <= 254; h++) {
					print net "." h
				}
			}
		}
	}' "$csv_file" > "$out_file"
	[ -s "$out_file" ]
}

cfip_merge_csv() {
	local primary_csv="$1"
	local extra_csv="$2"
	local out_csv="$3"

	awk -F',' '
	FNR == 1 && NR == 1 { print; next }
	FNR == 1 { next }
	{
		gsub(/\r/, "", $0)
		ip = $1
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", ip)
		if (ip == "" || (ip in seen)) next
		seen[ip] = 1
		print
	}' "$primary_csv" "$extra_csv" > "$out_csv"
}

cfip_save_discovered_subnets() {
	local out_json="$1"
	local max_total="${2:-0}"
	[ -s "$out_json" ] || return 0

	local cur_custom existing_nets new_nets added_count total_nets
	cur_custom="$(cfip_uci_get custom_ips '')"

	existing_nets="$(printf '%s\n' "$cur_custom" | awk '
	{
		gsub(/\r/, "", $0)
		sub(/#.*/, "", $0)
		gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
		if ($0 ~ /^([0-9]{1,3}\.){3}0\/24$/) print $0
	}')"

	total_nets="$(printf '%s\n' "$existing_nets" | awk 'NF{c++} END{print c+0}')"
	if [ "$max_total" -gt 0 ] 2>/dev/null && [ "$total_nets" -ge "$max_total" ]; then
		cfip_log INFO "Auto-save skipped: custom_ips already has $total_nets /24 subnets (limit=$max_total)"
		return 0
	fi

	new_nets="$(awk -F'"' -v exist="$existing_nets" -v cur_cnt="$total_nets" -v max_n="$max_total" '
	BEGIN {
		n_ex = split(exist, arr, "\n")
		for (i = 1; i <= n_ex; i++) {
			if (arr[i] != "") seen[arr[i]] = 1
		}
	}
	{
		for (i = 1; i <= NF; i++) {
			if ($i == "ip" && $(i+1) ~ /^:[[:space:]]*$/ && (i + 2) <= NF) {
				ip = $(i+2)
				if (ip ~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/) {
					split(ip, o, ".")
					net = o[1] "." o[2] "." o[3] ".0/24"
					if (!(net in seen) && (max_n <= 0 || (cur_cnt + add_cnt) < max_n)) {
						seen[net] = 1
						add_cnt++
						print net
					}
				}
			}
		}
	}' "$out_json")"

	[ -z "$new_nets" ] && return 0

	added_count="$(printf '%s\n' "$new_nets" | awk 'NF{c++} END{print c+0}')"
	local updated_custom
	if [ -n "$cur_custom" ]; then
		updated_custom="$(printf '%s\n%s' "$cur_custom" "$new_nets")"
	else
		updated_custom="$new_nets"
	fi

	if uci set "cfip.main.custom_ips=${updated_custom}" 2>/dev/null && uci commit cfip 2>/dev/null; then
		if [ -f /etc/config/cfip ]; then
			chmod 0600 /etc/config/cfip 2>/dev/null || true
		fi
		cfip_log INFO "Auto-saved $added_count new golden /24 subnets to custom_ips: $(printf '%s' "$new_nets" | tr '\n' ' ')"
	else
		cfip_log WARN "Failed to save newly discovered /24 subnets to UCI"
	fi
}

cfip_format_results() {
	local raw_csv="$1"
	local top_n="$2"
	local out_format="$3"
	local out_txt="$4"
	local out_json="$5"
	local filter_zero="${6:-1}"
	local clean_rows="${raw_csv}.rows.$$"

	awk -F',' -v max_n="$top_n" -v fz="$filter_zero" '
	BEGIN {
		city["HKG"]="香港"; city["TPE"]="台北"; city["KHH"]="高雄"; city["MFM"]="澳門"
		city["NRT"]="東京"; city["KIX"]="大阪"; city["FUK"]="福岡"; city["OKA"]="沖繩"
		city["ICN"]="首爾"; city["SIN"]="新加坡"; city["KUL"]="吉隆坡"; city["BKK"]="曼谷"
		city["MNL"]="馬尼拉"; city["CGK"]="雅加達"; city["HAN"]="河內"; city["SGN"]="胡志明市"
		city["DEL"]="新德里"; city["BOM"]="孟買"; city["MAA"]="清奈"; city["DXB"]="杜拜"
		city["DOH"]="杜哈"; city["SJC"]="聖荷西"; city["LAX"]="洛杉磯"; city["SEA"]="西雅圖"
		city["SFO"]="舊金山"; city["ORD"]="芝加哥"; city["DFW"]="達拉斯"; city["IAH"]="休士頓"
		city["IAD"]="華盛頓"; city["EWR"]="紐瓦克"; city["JFK"]="紐約"; city["BOS"]="波士頓"
		city["ATL"]="亞特蘭大"; city["MIA"]="邁阿密"; city["DEN"]="丹佛"; city["PHX"]="鳳凰城"
		city["LAS"]="拉斯維加斯"; city["YYZ"]="多倫多"; city["YVR"]="溫哥華"; city["YUL"]="蒙特婁"
		city["LHR"]="倫敦"; city["MAN"]="曼徹斯特"; city["FRA"]="法蘭克福"; city["MUC"]="慕尼黑"
		city["DUS"]="杜塞道夫"; city["AMS"]="阿姆斯特丹"; city["CDG"]="巴黎"; city["MRS"]="馬賽"
		city["MAD"]="馬德里"; city["BCN"]="巴塞隆納"; city["MXP"]="米蘭"; city["FCO"]="羅馬"
		city["ZRH"]="蘇黎世"; city["VIE"]="維也納"; city["WAW"]="華沙"; city["PRG"]="布拉格"
		city["ARN"]="斯德哥爾摩"; city["CPH"]="哥本哈根"; city["OSL"]="奧斯陸"; city["HEL"]="赫爾辛基"
		city["DUB"]="都柏林"; city["IST"]="伊斯坦堡"; city["SYD"]="雪梨"; city["MEL"]="墨爾本"
		city["BNE"]="布里斯本"; city["PER"]="伯斯"; city["AKL"]="奧克蘭"; city["GRU"]="聖保羅"
		city["JNB"]="約翰尼斯堡"
	}
	NR == 1 { next }
	{
		gsub(/\r/, "", $0)
		ip = $1; gsub(/^[[:space:]]+|[[:space:]]+$/, "", ip)
		if (ip == "" || (ip !~ /^([0-9]{1,3}\.){3}[0-9]{1,3}$/ && ip !~ /^[0-9A-Fa-f:]+$/)) next
		loss = $4; gsub(/^[[:space:]]+|[[:space:]]+$/, "", loss)
		lat = $5 + 0
		spd = $6 + 0
		colo = $7; gsub(/^[[:space:]]+|[[:space:]]+$/, "", colo)
		if (spd > 0) nonzero++
		raw_cnt++
		raw_ip[raw_cnt] = ip
		raw_loss[raw_cnt] = loss
		raw_lat[raw_cnt] = lat
		raw_spd[raw_cnt] = spd
		raw_colo[raw_cnt] = colo
	}
	END {
		n = 0
		for (i = 1; i <= raw_cnt; i++) {
			if (fz == "1" && nonzero > 0 && raw_spd[i] <= 0) continue
			n++
			r_ip[n] = raw_ip[i]
			r_loss[n] = raw_loss[i]
			r_lat[n] = raw_lat[i]
			r_spd[n] = raw_spd[i]
			r_colo[n] = raw_colo[i]
		}

		# Pure AWK Shell Sort: speed descending, latency ascending
		for (gap = int(n / 2); gap > 0; gap = int(gap / 2)) {
			for (i = gap + 1; i <= n; i++) {
				t_ip = r_ip[i]; t_loss = r_loss[i]; t_lat = r_lat[i]; t_spd = r_spd[i]; t_colo = r_colo[i]
				for (j = i; j > gap; j -= gap) {
					p_spd = r_spd[j - gap]; p_lat = r_lat[j - gap]
					if (p_spd < t_spd || (p_spd == t_spd && p_lat > t_lat)) {
						r_ip[j] = r_ip[j - gap]; r_loss[j] = r_loss[j - gap]; r_lat[j] = r_lat[j - gap]
						r_spd[j] = r_spd[j - gap]; r_colo[j] = r_colo[j - gap]
					} else {
						break
					}
				}
				r_ip[j] = t_ip; r_loss[j] = t_loss; r_lat[j] = t_lat; r_spd[j] = t_spd; r_colo[j] = t_colo
			}
		}

		limit = (n < max_n) ? n : max_n
		for (k = 1; k <= limit; k++) {
			c_up = toupper(r_colo[k])
			if (c_up != "" && c_up != "N/A" && c_up != "CURL") {
				c_fmt = (c_up in city) ? (c_up "(" city[c_up] ")") : c_up
			} else {
				c_fmt = r_colo[k]
			}
			printf "%d|%s|%s|%.2f|%.2f|%s\n", k, r_ip[k], r_loss[k], r_lat[k], r_spd[k], c_fmt
		}
	}' "$raw_csv" > "$clean_rows"

	local valid_count
	valid_count="$(wc -l < "$clean_rows" 2>/dev/null || echo 0)"
	if [ "$valid_count" -eq 0 ]; then
		rm -f "$clean_rows"
		return 1
	fi

	if awk -F'|' '($4 + 0) < 1.0 { found=1 } END { exit (found ? 0 : 1) }' "$clean_rows"; then
		cfip_log WARN "Detected sub-1ms latency; traffic may still be hitting local proxy (e.g. honk/dae requires pname rule)"
	fi

	case "$out_format" in
		csv)
			printf 'rank,ip,loss,latency_ms,speed_mbs,colo\n' > "$out_txt"
			awk -F'|' '{printf "%s,%s,%s,%s,%s,%s\n", $1, $2, $3, $4, $5, $6}' "$clean_rows" >> "$out_txt"
			;;
		ip_comment)
			awk -F'|' '{
				lat_int = sprintf("%.0f", $4 + 0)
				if ($6 != "" && $6 != "N/A" && $6 != "CURL") {
					printf "%s#%s:%sms | %s MB/s\n", $2, $6, lat_int, $5
				} else {
					printf "%s#%sms | %s MB/s\n", $2, lat_int, $5
				}
			}' "$clean_rows" > "$out_txt"
			;;
		ip_only|*)
			awk -F'|' '{print $2}' "$clean_rows" > "$out_txt"
			;;
	esac

	# shellcheck disable=SC1091
	. /usr/share/libubox/jshn.sh
	json_init
	json_add_string "updated_at" "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo '')"
	json_add_int "count" "$valid_count"
	json_add_array "items"
	while IFS='|' read -r rank ip loss lat spd colo; do
		json_add_object ""
		json_add_int "rank" "$rank"
		json_add_string "ip" "$ip"
		json_add_string "loss" "$loss"
		json_add_string "latency_ms" "$lat"
		json_add_string "speed_mbs" "$spd"
		json_add_string "colo" "$colo"
		json_close_object
	done < "$clean_rows"
	json_close_array
	json_dump > "$out_json"

	rm -f "$clean_rows"
	return 0
}

cfip_run_probe() {
	local source_file="$1"
	local out_txt="$2"
	local out_json="$3"

	local probe_mode cfst_bin threads min_latency max_latency min_speed filter_zero speed_url top_n out_format
	local direct_connect direct_nft wan_dev httping cfcolo verify_domain verify_ws auto_expand auto_save has_verify
	probe_mode="$(cfip_uci_get probe_mode 'auto')"
	cfst_bin="$(cfip_uci_get cfst_bin '/usr/bin/cfst')"
	threads="$(cfip_uci_get threads '200')"
	min_latency="$(cfip_uci_get min_latency '1')"
	max_latency="$(cfip_uci_get max_latency '250')"
	min_speed="$(cfip_uci_get min_speed '0')"
	filter_zero="$(cfip_uci_get filter_zero_speed '1')"
	speed_url="$(cfip_uci_get speed_url 'https://speed.cloudflare.com/__down?bytes=50000000')"
	top_n="$(cfip_uci_get top_n '10')"
	out_format="$(cfip_uci_get output_format 'ip_only')"
	direct_connect="$(cfip_uci_get direct_connect '1')"
	direct_nft="$(cfip_uci_get direct_nft_bypass '1')"
	httping="$(cfip_uci_get httping '0')"
	cfcolo="$(cfip_uci_get cfcolo '')"
	verify_domain="$(cfip_uci_get verify_domain '')"
	verify_ws="$(cfip_uci_get verify_ws '1')"
	auto_expand="$(cfip_uci_get auto_expand_24 '1')"
	auto_save="$(cfip_uci_get auto_save_24 '0')"
	wan_dev=""
	has_verify=0
	[ -n "$verify_domain" ] && has_verify=1

	if [ "$direct_connect" = "1" ]; then
		wan_dev="$(cfip_detect_wan_dev)"
		cfip_log INFO "Direct connect enabled (wan_dev=${wan_dev:-none}, nft_bypass=$direct_nft)"
		cfip_direct_enter "$direct_nft"
	fi

	local raw_csv="${CFIP_RUN_DIR}/probe_raw.$$.csv"
	local pass1_src="${CFIP_RUN_DIR}/pass1_src.$$.txt"
	local ok=1 used_cfst=0 pass1_dd=0

	if [ "$auto_expand" = "1" ]; then
		case "$probe_mode" in
			cfst) [ -x "$cfst_bin" ] && pass1_dd=1 ;;
			auto|*) [ -x "$cfst_bin" ] && pass1_dd=1 ;;
		esac
	fi

	cfip_pre_expand_saved_24 "$source_file" "$pass1_src" 0

	case "$probe_mode" in
		cfst)
			if [ -x "$cfst_bin" ]; then
				used_cfst=1
				cfip_probe_cfst "$pass1_src" "$raw_csv" "$cfst_bin" "$threads" "$min_latency" "$max_latency" "$min_speed" "$speed_url" "$top_n" "$httping" "$cfcolo" "$has_verify" "$pass1_dd" && ok=0
			else
				cfip_log ERROR "cfst binary not found or not executable: $cfst_bin"
				ok=1
			fi
			;;
		curl)
			cfip_probe_curl "$source_file" "$raw_csv" "$min_latency" "$max_latency" "$min_speed" "$speed_url" "$top_n" "$direct_connect" "$wan_dev" "$cfcolo" && ok=0
			;;
		auto|*)
			if [ -x "$cfst_bin" ]; then
				used_cfst=1
				cfip_probe_cfst "$pass1_src" "$raw_csv" "$cfst_bin" "$threads" "$min_latency" "$max_latency" "$min_speed" "$speed_url" "$top_n" "$httping" "$cfcolo" "$has_verify" "$pass1_dd" && ok=0
			else
				cfip_log WARN "cfst not found at $cfst_bin, falling back to built-in curl probe"
				cfip_probe_curl "$source_file" "$raw_csv" "$min_latency" "$max_latency" "$min_speed" "$speed_url" "$top_n" "$direct_connect" "$wan_dev" "$cfcolo" && ok=0
			fi
			;;
	esac
	rm -f "$pass1_src"

	if [ "$ok" -eq 0 ] && [ "$used_cfst" = "1" ] && [ "$pass1_dd" = "1" ]; then
		if [ "$has_verify" = "1" ]; then
			cfip_dedup_by_24 "$raw_csv"
			cfip_log INFO "Pass 1: running domain/WS 403 pre-filter across $(cfip_count_csv_rows "$raw_csv" 0) unique /24 subnets (no limit)"
			if ! cfip_verify_domain_csv "$raw_csv" "$verify_domain" "$verify_ws" "$top_n" "$direct_connect" "$wan_dev" 0 0 0; then
				cfip_log ERROR "All Pass 1 candidates rejected by custom domain verification ($verify_domain)"
				ok=1
			fi
		fi

		if [ "$ok" -eq 0 ]; then
			local pass1_cnt
			pass1_cnt="$(cfip_count_csv_rows "$raw_csv" 0)"
			if [ "$pass1_cnt" -gt 0 ]; then
				local expand_src="${CFIP_RUN_DIR}/expand24.$$.txt"
				local raw_csv2="${CFIP_RUN_DIR}/probe_raw2.$$.csv"

				if ! cfip_expand_subnets_24 "$raw_csv" "$expand_src" 0; then
					cp "$source_file" "$expand_src"
				fi

				local exp_total
				exp_total="$(wc -l < "$expand_src" 2>/dev/null || echo 0)"
				cfip_log INFO "Pass 1 kept $pass1_cnt verified subnets; running Pass 2 full scan on $exp_total expanded IPs"

				if cfip_probe_cfst "$expand_src" "$raw_csv2" "$cfst_bin" "$threads" "$min_latency" "$max_latency" "$min_speed" "$speed_url" "$top_n" "$httping" "$cfcolo" "$has_verify" 0; then
					mv "$raw_csv2" "$raw_csv"
					cfip_log INFO "Pass 2 CloudflareST finished: total_rows=$(cfip_count_csv_rows "$raw_csv" 0), speed_ok_rows=$(cfip_count_csv_rows "$raw_csv" 1)"
				else
					cfip_log ERROR "Pass 2 full scan produced 0 valid IPs"
					ok=1
				fi
				rm -f "$expand_src" "$raw_csv2"
			else
				ok=1
			fi
		fi
	fi

	if [ "$ok" -eq 0 ] && [ "$has_verify" = "1" ]; then
		if ! cfip_verify_domain_csv "$raw_csv" "$verify_domain" "$verify_ws" "$top_n" "$direct_connect" "$wan_dev" "$filter_zero" 0 0; then
			cfip_log ERROR "All candidates rejected by custom domain verification ($verify_domain)"
			ok=1
		fi
	fi

	if [ "$direct_connect" = "1" ]; then
		cfip_direct_leave
	fi

	if [ "$ok" -ne 0 ]; then
		rm -f "$raw_csv"
		return 1
	fi

	cfip_format_results "$raw_csv" "$top_n" "$out_format" "$out_txt" "$out_json" "$filter_zero"
	local fmt_rc=$?
	rm -f "$raw_csv"

	if [ "$fmt_rc" -eq 0 ] && [ "$auto_save" = "1" ]; then
		cfip_save_discovered_subnets "$out_json" 0
	fi

	return "$fmt_rc"
}
