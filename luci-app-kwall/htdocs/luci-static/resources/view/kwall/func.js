function isBase64(str) {
	if (str == null) return false;
	const base64Regex = /^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{4})$/;
	return base64Regex.test(String(str));
}

function decodeIfBase64(str) {
	if (str == null) return '';
	str = String(str);
	try {
		let s = str.replace(/-/g, '+').replace(/_/g, '/');
		while (s.length % 4) s += '=';
		const decoded = decodeURIComponent(
			atob(s).split('').map(c =>
				'%' + c.charCodeAt(0).toString(16).padStart(2, '0')
			).join('')
		);
		if (btoa(unescape(encodeURIComponent(decoded))).replace(/=+$/, '') === s.replace(/=+$/, '')) {
			return decoded;
		}
	} catch (e) {}
	return str;
}

function isUUID(str) {
	if (str == null) return false;
	const uuidRegex = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
	return uuidRegex.test(String(str));
}

function waitForElement(selector, callback) {
	const el = document.querySelector(selector);
	if (el) return callback(el);
	const observer = new MutationObserver(() => {
		const el = document.querySelector(selector);
		if (el) {
			observer.disconnect();
			callback(el);
		}
	});
	observer.observe(document.body, { childList: true, subtree: true });
}

function pwPreview(params) {
	const url = new URL(window.location.href);
	["node", "type", "protocol", "shunt_group"].forEach(function(key) {
		url.searchParams.delete("pw_" + key);
	});
	const draftMatch = (url.pathname || "").match(/\/node_config\/(new_[A-Za-z0-9_]+)/);
	if (draftMatch) {
		const dSid = draftMatch[1];
		const rmkEl = document.querySelector('input[name="cbid.kwall.' + dSid + '.remarks"]');
		const grpEl = document.querySelector('input[name="cbid.kwall.' + dSid + '.group"], select[name="cbid.kwall.' + dSid + '.group"]');
		if (rmkEl && rmkEl.value.trim() !== "") url.searchParams.set("remarks", rmkEl.value.trim());
		if (grpEl) {
			const gv = grpEl.value.trim();
			if (gv && gv.toLowerCase() !== "default") url.searchParams.set("group", gv);
			else url.searchParams.delete("group");
		}
	}
	Object.keys(params || {}).forEach(function(key) {
		if (params[key] !== undefined && params[key] !== null) {
			url.searchParams.set("pw_" + key, params[key]);
			if (draftMatch && key === "protocol") url.searchParams.set("protocol", params[key]);
		}
	});
	const cleanSearch = url.search ? url.search.replace(/\+/g, "%20") : "";
	window.location.replace(url.origin + url.pathname + cleanSearch + (url.hash || ""));
}

function getOption(config, section, opt) {
	let obj = null;
	const id = `cbid.${config}.${section}.${opt}`;
	const byName = document.getElementsByName(id);
	if (byName && byName.length > 0) {
		for (let i = 0; i < byName.length; i++) {
			if (byName[i].type !== 'hidden') {
				obj = byName[i];
				break;
			}
		}
		if (!obj) obj = byName[0];
	}
	if (!obj) {
		obj = document.getElementById('widget.' + id);
	}
	if (!obj) {
		const byId = document.getElementById(id);
		if (byId) {
			if (byId.tagName === 'INPUT' || byId.tagName === 'SELECT' || byId.tagName === 'TEXTAREA') {
				obj = byId;
			} else if (byId.querySelector) {
				obj = byId.querySelector('input:not([type="hidden"]), select, textarea, input[type="hidden"]') || byId;
			} else {
				obj = byId;
			}
		}
	}
	if (obj) {
		//lua luci combobox
		const combobox = document.getElementById('cbi.combobox.' + id);
		if (combobox) {
			obj.combobox = combobox;
		}
		return obj;
	} else {
		return null;
	}
}

(function () {
	if (window.pwDetectRegionAliases && window.pwMatchNodeQuery) return;
	var REGION_SPECS = [
		['HK', ['香港', '深港', '沪港', '广港'], ['hong kong', 'hongkong', 'hkg']],
		['TW', ['台湾', '台北', '新北', '高雄', '台中', '彰化'], ['taiwan', 'taipei', 'tpe', 'hinet']],
		['MO', ['澳门'], ['macao', 'macau', 'mfm']],
		['JP', ['日本', '东京', '大阪', '名古屋', '埼玉', '福冈'], ['japan', 'tokyo', 'osaka', 'nrt', 'hnd', 'kix', 'tyo']],
		['SG', ['新加坡', '狮城'], ['singapore', 'sgp', 'sin']],
		['KR', ['韩国', '首尔', '仁川', '釜山'], ['korea', 'seoul', 'icn', 'kor']],
		['US', ['美国', '洛杉矶', '圣何塞', '西雅图', '硅谷', '芝加哥', '达拉斯', '纽约', '凤凰城', '波特兰', '弗吉尼亚', '亚特兰大'], ['united states', 'usa', 'america', 'los angeles', 'san jose', 'seattle', 'new york', 'dallas', 'chicago', 'lax', 'sjc', 'sea', 'ord', 'ewr', 'iad', 'dfw']],
		['CA', ['加拿大', '多伦多', '温哥华', '蒙特利尔'], ['canada', 'toronto', 'vancouver', 'yyz', 'yvr']],
		['GB', ['英国', '伦敦', '曼彻斯特'], ['united kingdom', 'britain', 'england', 'london', 'uk', 'gbr', 'lhr']],
		['DE', ['德国', '法兰克福', '慕尼黑', '柏林'], ['germany', 'frankfurt', 'munich', 'berlin', 'fra', 'deu']],
		['NL', ['荷兰', '阿姆斯特丹'], ['netherlands', 'holland', 'amsterdam', 'ams', 'nld']],
		['FR', ['法国', '巴黎', '马赛'], ['france', 'paris', 'cdg', 'mrs']],
		['RU', ['俄罗斯', '莫斯科', '圣彼得堡', '伯力', '海参崴'], ['russia', 'moscow', 'svo', 'dme', 'rus']],
		['AU', ['澳大利亚', '澳洲', '悉尼', '墨尔本'], ['australia', 'sydney', 'melbourne', 'syd', 'mel', 'aus']],
		['IN', ['印度', '孟买', '新德里', '班加罗尔'], ['india', 'mumbai', 'delhi', 'bom']],
		['ID', ['印尼', '印度尼西亚', '雅加达'], ['indonesia', 'jakarta', 'cgk']],
		['MY', ['马来西亚', '大马', '吉隆坡'], ['malaysia', 'kuala lumpur', 'kul', 'mys']],
		['TH', ['泰国', '曼谷'], ['thailand', 'bangkok', 'bkk', 'tha']],
		['VN', ['越南', '河内', '胡志明'], ['vietnam', 'hanoi', 'ho chi minh', 'sgn', 'han', 'vnm']],
		['PH', ['菲律宾', '马尼拉'], ['philippines', 'manila', 'mnl', 'phl']],
		['TR', ['土耳其', '伊斯坦布尔'], ['turkey', 'turkiye', 'istanbul', 'ist', 'tur']],
		['AE', ['阿联酋', '迪拜', '阿布扎比'], ['uae', 'dubai', 'abu dhabi', 'dxb']],
		['BR', ['巴西', '圣保罗'], ['brazil', 'sao paulo', 'gru', 'bra']],
		['AR', ['阿根廷', '布宜诺斯艾利斯'], ['argentina', 'buenos aires', 'eze']],
		['CL', ['智利', '圣地亚哥'], ['chile', 'santiago', 'scl']],
		['MX', ['墨西哥'], ['mexico', 'mex']],
		['CH', ['瑞士', '苏黎世', '日内瓦'], ['switzerland', 'zurich', 'zrh', 'che']],
		['SE', ['瑞典', '斯德哥尔摩'], ['sweden', 'stockholm', 'arn', 'swe']],
		['IT', ['意大利', '米兰', '罗马'], ['italy', 'milan', 'rome', 'mxp', 'ita']],
		['ES', ['西班牙', '马德里', '巴塞罗那'], ['spain', 'madrid', 'barcelona', 'mad', 'esp']],
		['PL', ['波兰', '华沙'], ['poland', 'warsaw', 'waw']],
		['IE', ['爱尔兰', '都柏林'], ['ireland', 'dublin', 'dub']],
		['ZA', ['南非', '约翰内斯堡'], ['south africa', 'johannesburg', 'jnb']],
		['IL', ['以色列', '特拉维夫'], ['israel', 'tel aviv', 'tlv']],
		['UA', ['乌克兰', '基辅'], ['ukraine', 'kyiv', 'kiev']],
		['CN', ['中国', '大陆', '内地', '上海', '北京', '深圳', '广州'], ['china', 'mainland', 'shanghai', 'beijing', 'shenzhen']]
	];
	var REGION_BY_CODE = {};
	for (var i = 0; i < REGION_SPECS.length; i++) {
		var sp = REGION_SPECS[i];
		REGION_BY_CODE[sp[0]] = sp[0].toLowerCase() + ' ' + sp[1].join(' ') + ' ' + sp[2].join(' ');
	}
	var aliasCache = {};

	window.pwDetectRegionAliases = function (name) {
		if (!name) return '';
		var s = String(name);
		if (Object.prototype.hasOwnProperty.call(aliasCache, s)) return aliasCache[s];
		var found = {}, out = [];
		function addCode(cc) {
			if (cc === 'UK') cc = 'GB';
			if (REGION_BY_CODE[cc] && !found[cc]) {
				found[cc] = true;
				out.push(REGION_BY_CODE[cc]);
			}
		}
		try {
			var flagRe = /[\uD83C][\uDDE6-\uDDFF][\uD83C][\uDDE6-\uDDFF]/g, fm;
			while ((fm = flagRe.exec(s)) !== null) {
				addCode(String.fromCharCode(fm[0].charCodeAt(1) - 0xDDE6 + 65, fm[0].charCodeAt(3) - 0xDDE6 + 65));
			}
		} catch (e) {}
		var low = s.toLowerCase();
		for (var i = 0; i < REGION_SPECS.length; i++) {
			var code = REGION_SPECS[i][0], zh = REGION_SPECS[i][1], en = REGION_SPECS[i][2], hit = false;
			for (var z = 0; z < zh.length; z++) {
				if (s.indexOf(zh[z]) >= 0) { hit = true; break; }
			}
			if (!hit) {
				for (var w = 0; w < en.length; w++) {
					var idx = low.indexOf(en[w]);
					if (idx >= 0) {
						var bOk = (idx === 0) || !/[a-z]/.test(low.charAt(idx - 1));
						var aIdx = idx + en[w].length;
						var aOk = (aIdx >= low.length) || !/[a-z]/.test(low.charAt(aIdx));
						if (bOk && aOk) { hit = true; break; }
					}
				}
			}
			if (hit) addCode(code);
		}
		var upRe = /(?:^|[^A-Za-z])([A-Z]{2})(?=$|[^A-Za-z])/g, um;
		while ((um = upRe.exec(s)) !== null) {
			var cc = um[1] === 'UK' ? 'GB' : um[1];
			if (cc === 'GB' && /\d\s*$/.test(s.slice(0, um.index + um[0].length - 2))) continue;
			addCode(cc);
		}
		var res = out.join(' ');
		aliasCache[s] = res;
		return res;
	};

	window.pwMatchNodeQuery = function (haystack, rawQuery, compiledRe) {
		if (compiledRe) {
			return window.pwTestSafeRegex ? window.pwTestSafeRegex(compiledRe, haystack) : compiledRe.test(String(haystack || '').slice(0, 512));
		}
		var q = String(rawQuery || '').toLowerCase().trim();
		if (!q) return true;
		var h = String(haystack || '').toLowerCase();
		var parts = q.split(/\s+/);
		for (var i = 0; i < parts.length; i++) {
			if (parts[i] && h.indexOf(parts[i]) < 0) return false;
		}
		return true;
	};

	window.pwMatchNodeName = function (rawName, rawQuery, compiledRe) {
		if (!rawQuery && !compiledRe) return true;
		var nm = String(rawName || '');
		return window.pwMatchNodeQuery(nm + ' ' + window.pwDetectRegionAliases(nm), rawQuery, compiledRe);
	};

	window.pwNormalizeNodeRemark = function (rawName) {
		var s = String(rawName == null ? '' : rawName);
		if (s.indexOf('\uD83C\uDFF3') !== -1 && /(台湾|台北|新北|高雄|台中|彰化|taiwan|taipei|hinet|(?:^|[^A-Za-z])TW(?:$|[^A-Za-z]))/i.test(s)) {
			s = s.replace(/\uD83C\uDFF3\uFE0F?\u200D\uD83C\uDF08/g, '\uD83C\uDDF9\uD83C\uDDFC');
		}
		return s;
	};
})();

