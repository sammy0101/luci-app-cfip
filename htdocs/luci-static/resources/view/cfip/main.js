'use strict';
'require view';
'require form';
'require uci';
'require rpc';
'require ui';
'require poll';

var callGetStatus = rpc.declare({
	object: 'luci.cfip',
	method: 'get_status',
	expect: {}
});

var callGetResults = rpc.declare({
	object: 'luci.cfip',
	method: 'get_results',
	expect: {}
});

var callGetLog = rpc.declare({
	object: 'luci.cfip',
	method: 'get_log',
	expect: {}
});

var callRunNow = rpc.declare({
	object: 'luci.cfip',
	method: 'run_now',
	expect: {}
});

var callSyncGithub = rpc.declare({
	object: 'luci.cfip',
	method: 'sync_github',
	expect: {}
});

var callDownloadCfst = rpc.declare({
	object: 'luci.cfip',
	method: 'download_cfst',
	params: ['arch'],
	expect: {}
});

var callClearLog = rpc.declare({
	object: 'luci.cfip',
	method: 'clear_log',
	expect: {}
});

var COLO_GROUPS = [
	{
		region: '亞太地區',
		items: [
			['HKG', '香港'], ['TPE', '台北'], ['KHH', '高雄'], ['MFM', '澳門'],
			['NRT', '東京'], ['KIX', '大阪'], ['FUK', '福岡'], ['OKA', '沖繩'],
			['ICN', '首爾'], ['SIN', '新加坡'], ['KUL', '吉隆坡'], ['BKK', '曼谷'],
			['MNL', '馬尼拉'], ['CGK', '雅加達'], ['HAN', '河內'], ['SGN', '胡志明市'],
			['DEL', '新德里'], ['BOM', '孟買'], ['MAA', '清奈']
		]
	},
	{
		region: '北美洲',
		items: [
			['SJC', '聖荷西'], ['LAX', '洛杉磯'], ['SEA', '西雅圖'], ['SFO', '舊金山'],
			['ORD', '芝加哥'], ['DFW', '達拉斯'], ['IAH', '休士頓'], ['IAD', '華盛頓'],
			['EWR', '紐瓦克'], ['JFK', '紐約'], ['BOS', '波士頓'], ['ATL', '亞特蘭大'],
			['MIA', '邁阿密'], ['DEN', '丹佛'], ['PHX', '鳳凰城'], ['LAS', '拉斯維加斯'],
			['YYZ', '多倫多'], ['YVR', '溫哥華'], ['YUL', '蒙特婁']
		]
	},
	{
		region: '歐洲地區',
		items: [
			['LHR', '倫敦'], ['MAN', '曼徹斯特'], ['FRA', '法蘭克福'], ['MUC', '慕尼黑'],
			['DUS', '杜塞道夫'], ['AMS', '阿姆斯特丹'], ['CDG', '巴黎'], ['MRS', '馬賽'],
			['MAD', '馬德里'], ['BCN', '巴塞隆納'], ['MXP', '米蘭'], ['FCO', '羅馬'],
			['ZRH', '蘇黎世'], ['VIE', '維也納'], ['WAW', '華沙'], ['PRG', '布拉格'],
			['ARN', '斯德哥爾摩'], ['CPH', '哥本哈根'], ['OSL', '奧斯陸'], ['HEL', '赫爾辛基'],
			['DUB', '都柏林'], ['IST', '伊斯坦堡']
		]
	},
	{
		region: '大洋洲、中東與其他',
		items: [
			['SYD', '雪梨'], ['MEL', '墨爾本'], ['BNE', '布里斯本'], ['PER', '伯斯'],
			['AKL', '奧克蘭'], ['DXB', '杜拜'], ['DOH', '杜哈'], ['GRU', '聖保羅'],
			['JNB', '約翰尼斯堡']
		]
	}
];

function parseColoList(val) {
	return String(val || '')
		.toUpperCase()
		.split(',')
		.map(function(s) { return s.replace(/[^A-Z]/g, ''); })
		.filter(function(s) { return s.length > 0; });
}

function setInputValue(inputEl, newVal) {
	if (!inputEl)
		return;
	inputEl.value = newVal;
	inputEl.dispatchEvent(new Event('input', { bubbles: true }));
	inputEl.dispatchEvent(new Event('change', { bubbles: true }));
}

function showColoModal(inputEl) {
	var badgeEls = [];

	function refreshBadges() {
		var selected = parseColoList(inputEl ? inputEl.value : '');
		badgeEls.forEach(function(entry) {
			var active = selected.indexOf(entry.code) !== -1;
			entry.btn.style.background = active ? '#0069d9' : '';
			entry.btn.style.color = active ? '#fff' : '';
			entry.btn.style.borderColor = active ? '#0062cc' : '#555';
		});
	}

	var groupNodes = COLO_GROUPS.map(function(grp) {
		var btns = grp.items.map(function(pair) {
			var code = pair[0];
			var city = pair[1];
			var btn = E('button', {
				'type': 'button',
				'class': 'btn cbi-button',
				'style': 'margin:0; padding:5px 10px; font-size:13px; line-height:1.4; border:1px solid #555; transition:none; transform:none; box-shadow:none;',
				'click': function() {
					var list = parseColoList(inputEl ? inputEl.value : '');
					var idx = list.indexOf(code);
					if (idx === -1)
						list.push(code);
					else
						list.splice(idx, 1);
					setInputValue(inputEl, list.join(','));
					refreshBadges();
				}
			}, code + ' ' + city);
			badgeEls.push({ code: code, btn: btn });
			return btn;
		});

		return E('div', { 'style': 'margin-bottom:14px;' }, [
			E('h4', { 'style': 'margin:6px 0 8px 0;' }, _(grp.region)),
			E('div', { 'style': 'display:flex; flex-wrap:wrap; gap:6px;' }, btns)
		]);
	});

	refreshBadges();

	ui.showModal(_('Cloudflare 機房代碼對照表 (-cfcolo)'), [
		E('p', {}, _('點擊機房標籤即可快速加入或移除；不選擇（留空）代表不限制機房。')),
		E('div', { 'style': 'margin-bottom:10px; display:flex; gap:8px; flex-wrap:wrap;' }, [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-action',
				'click': function() {
					setInputValue(inputEl, 'NRT,KIX,ICN,SIN,TPE,SJC,LAX,ORD');
					refreshBadges();
				}
			}, _('填入常用非香港 (日/韓/新/台/美)')),
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-reset',
				'click': function() {
					setInputValue(inputEl, '');
					refreshBadges();
				}
			}, _('清空全部'))
		]),
		E('div', {
			'style': 'max-height:56vh; overflow-y:auto; padding:6px 8px 6px 2px; overscroll-behavior:contain; transform:translateZ(0); backface-visibility:hidden;'
		}, groupNodes),
		E('div', { 'class': 'right', 'style': 'margin-top:12px;' }, [
			E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-positive',
				'click': ui.hideModal
			}, _('完成並關閉'))
		])
	]);
}

function formatPhase(phase) {
	var map = {
		idle: _('空閒待命'),
		collecting_sources: _('正在抓取與合併 IP 源...'),
		probing: _('正在進行延遲與下載測速...'),
		syncing: _('正在上傳至 GitHub...')
	};
	return map[phase] || phase || _('未知');
}

function formatSyncStatus(st) {
	var map = {
		never: _('尚未執行'),
		success: _('上傳成功'),
		unchanged: _('內容無變化（已略過）'),
		failed: _('上傳失敗（請檢視日誌）'),
		disabled: _('未啟用遠端同步'),
		skipped_empty: _('已觸發熔斷保護（保留舊清單）')
	};
	return map[st] || st || _('未知');
}

function formatDirectText(st) {
	if (!st || !st.direct_connect)
		return _('已關閉（跟隨系統預設路由）');
	var wan = st.wan_dev ? st.wan_dev : _('自動偵測');
	return _('已啟用強制直連（WAN: %s + cgroupv2/nft 旁路）').format(wan);
}

function renderResultsRows(tbody, data) {
	while (tbody.firstChild)
		tbody.removeChild(tbody.firstChild);

	var items = (data && Array.isArray(data.items)) ? data.items : [];
	if (items.length === 0) {
		tbody.appendChild(E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td center', 'colspan': '6' }, _('尚無優選結果，請點擊上方「立即執行優選」按鈕。'))
		]));
		return;
	}

	items.forEach(function(item) {
		tbody.appendChild(E('tr', { 'class': 'tr' }, [
			E('td', { 'class': 'td' }, String(item.rank || '')),
			E('td', { 'class': 'td' }, E('code', {}, String(item.ip || ''))),
			E('td', { 'class': 'td' }, String(item.latency_ms || '-') + ' ms'),
			E('td', { 'class': 'td' }, String(item.loss || '-')),
			E('td', { 'class': 'td' }, String(item.speed_mbs || '-') + ' MB/s'),
			E('td', { 'class': 'td' }, String(item.colo || '-'))
		]));
	});
}

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('cfip'),
			callGetStatus(),
			callGetResults(),
			callGetLog()
		]);
	},

	render: function(data) {
		var statusData = data[1] || {};
		var resultsData = data[2] || {};
		var logData = data[3] || {};

		var statusStateEl = E('strong', {}, formatPhase(statusData.phase));
		var engineEl = E('span', {}, statusData.cfst_ready ? _('CloudflareST 就緒') : _('未安裝 cfst（將自動使用 curl 備援）'));
		var directEl = E('span', {}, formatDirectText(statusData));
		var lastRunEl = E('span', {}, statusData.last_run || _('尚未執行'));
		var countEl = E('span', {}, String(statusData.last_count || 0));
		var syncEl = E('span', {}, formatSyncStatus(statusData.last_sync_status) + (statusData.last_sync_time ? (' (' + statusData.last_sync_time + ')') : ''));
		var errEl = E('span', { 'style': 'color:#c00;' }, statusData.last_error || '');

		var runBtn = E('button', {
			'class': 'btn cbi-button cbi-button-apply',
			'click': ui.createHandlerFn(this, function() {
				return callRunNow().then(function() {
					ui.addNotification(null, E('p', _('已啟動背景優選任務，狀態將自動更新。')), 'info');
				});
			})
		}, _('立即執行優選並同步'));

		var syncBtn = E('button', {
			'class': 'btn cbi-button cbi-button-action',
			'click': ui.createHandlerFn(this, function() {
				return callSyncGithub().then(function() {
					ui.addNotification(null, E('p', _('已啟動 GitHub 上傳任務。')), 'info');
				});
			})
		}, _('僅上傳現有清單至 GitHub'));

		var dlBtn = E('button', {
			'class': 'btn cbi-button cbi-button-positive',
			'click': ui.createHandlerFn(this, function() {
				var arch = uci.get('cfip', 'main', 'cfst_arch') || 'amd64';
				ui.addNotification(null, E('p', _('正在下載 CloudflareST (%s)...').format(arch)), 'info');
				return callDownloadCfst(arch).then(function(res) {
					if (res && res.ok)
						ui.addNotification(null, E('p', String(res.message)), 'info');
					else
						ui.addNotification(null, E('p', String((res && res.message) || _('下載失敗'))), 'error');
				});
			})
		}, _('下載 / 更新 CloudflareST'));

		var lastLogText = (logData && logData.log) || '';
		var logBoxEl = E('pre', {
			'style': 'max-height:320px; overflow:auto; padding:12px; background:#1e1e1e; color:#d4d4d4; border-radius:4px; font-size:14px; line-height:1.5; margin:0; white-space:pre-wrap; overflow-wrap:anywhere;'
		}, lastLogText || _('（目前尚無日誌紀錄）'));

		var clearLogBtn = E('button', {
			'class': 'btn cbi-button cbi-button-reset',
			'click': ui.createHandlerFn(this, function() {
				return callClearLog().then(function() {
					lastLogText = '';
					logBoxEl.textContent = _('（日誌已清空）');
				});
			})
		}, _('清空日誌'));

		var statusSection = E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('即時運行狀態')),
			E('div', { 'class': 'table' }, [
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left', 'style': 'width:25%' }, _('目前階段')),
					E('div', { 'class': 'td left' }, statusStateEl)
				]),
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('測速引擎狀態')),
					E('div', { 'class': 'td left' }, engineEl)
				]),
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('直連防代理繞過')),
					E('div', { 'class': 'td left' }, directEl)
				]),
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('上次優選時間 / 數量')),
					E('div', { 'class': 'td left' }, [ lastRunEl, ' / ', countEl, ' IPs' ])
				]),
				E('div', { 'class': 'tr' }, [
					E('div', { 'class': 'td left' }, _('GitHub 同步狀態')),
					E('div', { 'class': 'td left' }, [ syncEl, ' ', errEl ])
				])
			]),
			E('div', { 'style': 'margin-top:12px; display:flex; gap:8px; flex-wrap:wrap;' }, [
				runBtn, syncBtn, dlBtn
			])
		]);

		var m, s, o;
		m = new form.Map('cfip', _('Cloudflare IP 優選與 GitHub 同步'),
			_('自動收集官方與自訂 IP 源進行延遲/速度篩選，輸出優選清單並定時推送至 GitHub 倉庫。'));

		s = m.section(form.NamedSection, 'main', 'cfip', _('參數設定'));
		s.anonymous = true;
		s.addremove = false;

		s.tab('general', _('基礎與測速設定'));
		s.tab('sources', _('IP 源管理'));
		s.tab('schedule', _('定時任務'));
		s.tab('github', _('GitHub 自動上傳'));

		o = s.taboption('general', form.Flag, 'enabled', _('啟用優選插件'));
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'direct_connect', _('強制直連測速（繞過本機代理插件）'),
			_('強烈建議開啟：清除代理環境變數、綁定 WAN 實體出口，避免經由 OpenClash / Passwall / HomeProxy 測速導致失真。'));
		o.default = '1';
		o.rmempty = false;

		o = s.taboption('general', form.Flag, 'direct_nft_bypass', _('啟用 cgroupv2 + nftables 代理鏈旁路'),
			_('僅對測速進程生效（不影響 LAN 設備），自動對代理插件 output 鏈插入臨時 return 並繞過 TUN。'));
		o.depends('direct_connect', '1');
		o.default = '1';

		o = s.taboption('general', form.Value, 'direct_iface', _('指定直連 WAN 介面名稱（留空自動偵測）'),
			_('預設留空會自動取得 network.interface.wan 實體介面（如 pppoe-wan、eth1）。'));
		o.depends('direct_connect', '1');
		o.placeholder = 'auto';

		o = s.taboption('general', form.ListValue, 'probe_mode', _('測速引擎模式'));
		o.value('auto', _('自動（優先 CloudflareST，無二進制則自動用 curl）'));
		o.value('cfst', _('強制使用 CloudflareST'));
		o.value('curl', _('僅使用內建輕量 curl'));

		o = s.taboption('general', form.ListValue, 'cfst_arch', _('CloudflareST 目標架構'));
		o.value('amd64', 'x86_64 (amd64)');
		o.value('arm64', 'ARM64 (aarch64)');
		o.value('armv7', 'ARMv7');
		o.value('386', 'x86 (32-bit)');

		o = s.taboption('general', form.ListValue, 'github_proxy_preset', _('GitHub 下載反代鏡像（用於下載 CloudflareST）'),
			_('若路由器直連 github.com 下載二進制檔緩慢或失敗，可選擇鏡像加速（不會用於傳送 PAT Token）。'));
		o.value('', _('不使用反代（直連 / 走路由器預設網路）'));
		o.value('https://ghfast.top', 'ghfast.top（韓國首爾節點）');
		o.value('https://gh-proxy.org', 'gh-proxy.org（gh-proxy 官方新網域）');
		o.value('https://gh-proxy.com', 'gh-proxy.com（高穩定公益鏡像）');
		o.value('https://ghproxy.net', 'ghproxy.net（高可用公益鏡像）');
		o.value('https://cdn.gh-proxy.com', 'cdn.gh-proxy.com（CDN 加速節點）');
		o.value('https://ghfile.geekertao.top', 'ghfile.geekertao.top（通用加速鏡像）');
		o.value('custom', _('自定義反代地址'));

		o = s.taboption('general', form.Value, 'github_api_proxy', _('自定義 GitHub 下載反代地址'));
		o.depends('github_proxy_preset', 'custom');
		o.placeholder = 'https://your-gh-proxy.example.com';

		o = s.taboption('general', form.Value, 'cfst_bin', _('CloudflareST 執行檔路徑'));
		o.default = '/usr/bin/cfst';

		o = s.taboption('general', form.Flag, 'httping', _('啟用 HTTPing 延遲測速（支援指定機房篩選）'),
			_('開啟後改用 HTTP 協定測速，並可於下方指定只要日/韓/新/美等機房，排除香港 HKG。'));
		o.default = '0';

		o = s.taboption('general', form.Value, 'cfcolo', _('指定機房代碼 (-cfcolo，留空不限地區)'),
			_('點擊右側「?」按鈕可開啟完整機房中英文對照表並點選；多個代碼以英文逗號分隔。'));
		o.depends('httping', '1');
		o.placeholder = 'NRT,KIX,ICN,SIN,TPE,SJC,LAX,ORD';
		o.renderWidget = function(section_id, option_index, cfgvalue) {
			var widget = form.Value.prototype.renderWidget.apply(this, [section_id, option_index, cfgvalue]);
			var inputEl = (widget.tagName === 'INPUT') ? widget : (widget.querySelector('input') || widget);
			var helpBtn = E('button', {
				'type': 'button',
				'class': 'btn cbi-button cbi-button-neutral',
				'style': 'margin-left:6px; min-width:30px; font-weight:bold;',
				'title': _('檢視 Cloudflare 機房代碼對照表'),
				'click': function(ev) {
					ev.preventDefault();
					showColoModal(inputEl);
				}
			}, '?');
			return E('div', { 'style': 'display:flex; align-items:center; flex-wrap:nowrap;' }, [
				widget,
				helpBtn
			]);
		};

		o = s.taboption('general', form.Value, 'verify_domain', _('自訂驗證網域 / URL（過濾 403 不可用 IP）'),
			_('填入你自己的網域或 WebSocket 端點（如 https://your.domain.com/ws）。測速後會以真實 TLS SNI 實測，自動剔除回傳 403 的 IP。'));
		o.placeholder = 'https://your.domain.com/ws';

		o = s.taboption('general', form.Flag, 'verify_ws', _('驗證時模擬 WebSocket Upgrade 握手'),
			_('建議開啟：發送 HTTP/1.1 Upgrade: websocket 標頭實測你的網域，專治測速正常但 WS 升級 403 的 IP。'));
		o.default = '1';

		o = s.taboption('general', form.Value, 'top_n', _('輸出優選 IP 數量'));
		o.datatype = 'range(1,200)';
		o.default = '10';

		o = s.taboption('general', form.Flag, 'auto_expand_24', _('自動展開命中 /24 子網深度優選（依下載速度降序）'),
			_('強烈建議開啟：第一輪僅測延遲與機房並先做網域 403 預篩，通過後再展開全部命中的 /24 全量 254 IP 於第二輪完整測速與複驗。'));
		o.default = '1';

		o = s.taboption('general', form.Flag, 'auto_save_24', _('自動將新發現的黃金 /24 網段加入「自訂 IP 源」'),
			_('開啟後每次掃描若有新的 /24 網段通過所有驗證，會自動去重並全部新增至「IP 源管理 → 自訂 IP 源」。'));
		o.default = '0';

		o = s.taboption('general', form.ListValue, 'output_format', _('本地與上傳清單格式'));
		o.value('ip_only', _('純 IP（每行一個）'));
		o.value('ip_comment', _('IP#節點(城市):延遲 | 速度（如 104.21.231.10#SEA(西雅圖):348ms | 27.76 MB/s）'));
		o.value('csv', _('完整 CSV（含排名/延遲/丟包/速度）'));

		o = s.taboption('general', form.Value, 'output_file', _('本地輸出檔案路徑'));
		o.default = '/etc/cfip/best_ips.txt';

		o = s.taboption('general', form.Value, 'min_latency', _('最小平均延遲下限 (ms，過濾本機代理迴環)'),
			_('設為 1 可自動過濾小於 1 ms 的本機代理迴環假延遲；設為 0 則不限制。'));
		o.datatype = 'uinteger';
		o.default = '1';

		o = s.taboption('general', form.Value, 'max_latency', _('最大平均延遲上限 (ms)'));
		o.datatype = 'uinteger';
		o.default = '400';

		o = s.taboption('general', form.Value, 'min_speed', _('最低下載速度下限 (MB/s，0 表示不限)'));
		o.default = '0';

		o = s.taboption('general', form.Flag, 'filter_zero_speed', _('過濾下載失敗（0.00 MB/s / N/A）節點'),
			_('開啟後只要有有效下載測速結果，會自動排除下載速度為 0.00 MB/s 的失敗 IP。'));
		o.default = '1';

		o = s.taboption('general', form.Value, 'threads', _('延遲測速並發線程數'));
		o.datatype = 'range(1,1000)';
		o.default = '200';

		o = s.taboption('general', form.Value, 'speed_url', _('下載測速 URL'));
		o.default = 'https://speed.cloudflare.com/__down?bytes=50000000';

		o = s.taboption('sources', form.Flag, 'include_cf_v4', _('包含 Cloudflare 官方即時 IPv4 段'),
			_('優先從官方 https://www.cloudflare.com/ips-v4 即時抓取最新列表，離線或失敗時自動降級內建清單。'));
		o.default = '1';

		o = s.taboption('sources', form.Flag, 'include_cf_v6', _('包含 Cloudflare 官方即時 IPv6 段'),
			_('優先從官方 https://www.cloudflare.com/ips-v6 即時抓取最新列表，離線或失敗時自動降級內建清單。'));
		o.default = '0';

		o = s.taboption('sources', form.TextValue, 'custom_ips', _('自訂 IP 源（自動識別 IP / CIDR / 訂閱 URL）'),
			_('每行輸入一筆，可自由混用 IP（1.1.1.1 / 1.1.1.1:443#備註）、CIDR 網段或遠端訂閱網址（https://...），支援以 # 開頭的註解。'));
		o.rows = 10;
		o.placeholder = '104.16.0.0/13\n1.1.1.1\nhttps://example.com/cf_ips.txt';

		o = s.taboption('schedule', form.Flag, 'cron_enabled', _('啟用定時自動優選'));
		o.rmempty = false;

		o = s.taboption('schedule', form.ListValue, 'cron_preset', _('執行週期'));
		o.value('*/30 * * * *', _('每 30 分鐘一次'));
		o.value('0 * * * *', _('每 1 小時一次'));
		o.value('0 */3 * * *', _('每 3 小時一次'));
		o.value('0 */6 * * *', _('每 6 小時一次'));
		o.value('0 */12 * * *', _('每 12 小時一次'));
		o.value('0 4 * * *', _('每天凌晨 04:00'));
		o.value('custom', _('自訂 Cron 表達式'));

		o = s.taboption('schedule', form.Value, 'cron_expr', _('自訂 Cron 表達式'));
		o.depends('cron_preset', 'custom');
		o.placeholder = '0 */4 * * *';

		o = s.taboption('github', form.Flag, 'github_enabled', _('優選後自動上傳至 GitHub'));
		o.rmempty = false;

		o = s.taboption('github', form.Value, 'github_repo', _('目標倉庫 (owner/repo)'));
		o.placeholder = 'yourname/cf-best-ips';

		o = s.taboption('github', form.Value, 'github_branch', _('目標分支 (Branch)'));
		o.default = 'main';

		o = s.taboption('github', form.Value, 'github_path', _('倉庫內目標檔案路徑'));
		o.default = 'best_ips.txt';

		o = s.taboption('github', form.Value, 'github_token', _('GitHub Fine-grained PAT Token'),
			_('需具備目標倉庫 Contents Read & Write 權限；儲存在 /etc/config/cfip (0600)。'));
		o.password = true;

		o = s.taboption('github', form.Value, 'commit_message', _('Git Commit 訊息'));
		o.default = 'chore(cfip): update best Cloudflare IPs';

		o = s.taboption('github', form.Value, 'github_upload_proxy', _('自建 GitHub API 反代地址 (可選)'),
			_('僅建議填寫自建的 api.github.com 反代（如 Cloudflare Workers）。切勿將 PAT Token 傳送給第三方公開下載站。'));
		o.placeholder = 'https://your-api-proxy.example.com';

		o = s.taboption('github', form.Flag, 'skip_unchanged', _('內容無變化時略過提交'));
		o.default = '1';

		var tbody = E('tbody', {});
		renderResultsRows(tbody, resultsData);

		var resultsSection = E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, _('最新優選 IP 清單（依下載速度由高到低排序）')),
			E('table', { 'class': 'table' }, [
				E('thead', {}, [
					E('tr', { 'class': 'tr table-titles' }, [
						E('th', { 'class': 'th' }, _('排名')),
						E('th', { 'class': 'th' }, _('IP 位址')),
						E('th', { 'class': 'th' }, _('平均延遲')),
						E('th', { 'class': 'th' }, _('丟包率')),
						E('th', { 'class': 'th' }, _('下載速度')),
						E('th', { 'class': 'th' }, _('節點 / 來源'))
					])
				]),
				tbody
			])
		]);

		var logSection = E('div', { 'class': 'cbi-section' }, [
			E('div', { 'style': 'display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px; margin-bottom:8px;' }, [
				E('h3', { 'style': 'margin:0;' }, _('運行日誌（超過 5MB 自動清除 / 機密 Token 已遮罩）')),
				clearLogBtn
			]),
			logBoxEl
		]);

		poll.add(function() {
			return Promise.all([
				callGetStatus(),
				callGetResults(),
				callGetLog()
			]).then(function(res) {
				var st = res[0] || {};
				var r = res[1] || {};
				var lg = res[2] || {};
				var nextLog = (lg && lg.log) || '';
				statusStateEl.textContent = formatPhase(st.phase);
				engineEl.textContent = st.cfst_ready ? _('CloudflareST 就緒') : _('未安裝 cfst（將自動使用 curl 備援）');
				directEl.textContent = formatDirectText(st);
				lastRunEl.textContent = st.last_run || _('尚未執行');
				countEl.textContent = String(st.last_count || 0);
				syncEl.textContent = formatSyncStatus(st.last_sync_status) + (st.last_sync_time ? (' (' + st.last_sync_time + ')') : '');
				errEl.textContent = st.last_error || '';
				runBtn.disabled = !!st.running;
				syncBtn.disabled = !!st.running;
				renderResultsRows(tbody, r);
				if (nextLog !== lastLogText) {
					lastLogText = nextLog;
					logBoxEl.textContent = nextLog || _('（目前尚無日誌紀錄）');
					logBoxEl.scrollTop = logBoxEl.scrollHeight;
				}
			});
		}, 3);

		return m.render().then(function(formEl) {
			var container = E('div', { 'class': 'cbi-map' }, [
				statusSection,
				formEl,
				resultsSection,
				logSection
			]);
			window.requestAnimationFrame(function() {
				logBoxEl.scrollTop = logBoxEl.scrollHeight;
			});
			return container;
		});
	}
});
