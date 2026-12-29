/* KWall Node Share URI Encoder/Decoder & QR Generator */
	const _lsmCfg = () => window.KW_LSM_CFG || {};
	const _lsmI18n = (k, fb) => ((_lsmCfg().i18n && _lsmCfg().i18n[k]) || fb || "");
	let has_singbox = _lsmCfg().has_singbox || "";
	let has_hysteria2 = _lsmCfg().has_hysteria2 || "";
	let ss_type = _lsmCfg().ss_type || "";
	let trojan_type = _lsmCfg().trojan_type || "";
	let vmess_type = _lsmCfg().vmess_type || "";
	let vless_type = _lsmCfg().vless_type || "";
	let hysteria2_type = _lsmCfg().hysteria2_type || "";
	let other_type = _lsmCfg().other_type || "";

	function padright(str, cnt, pad) {
		return str + Array(cnt + 1).join(pad);
	}

	function b64EncodeUnicode(str) {
		return btoa(encodeURIComponent(str).replace(/%([0-9A-F]{2})/g, function (match, p1) {
			return String.fromCharCode('0x' + p1);
		}));
	}

	function b64encutf8safe(str) {
		return b64EncodeUnicode(str).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, '');
	}

	function b64DecodeUnicode(str) {
		try {
			return decodeURIComponent(Array.prototype.map.call(atob(str), function (c) {
				return '%' + ('00' + c.charCodeAt(0).toString(16)).slice(-2);
			}).join(''));
		} catch (e) {}
		return str;
	}

	function b64decutf8safe(str) {
		const orig = str;
		let l;
		str = str.replace(/-/g, "+").replace(/_/g, "/");
		l = str.length;
		l = (4 - l % 4) % 4;
		if (l)
			str = padright(str, l, "=");
		const text = b64DecodeUnicode(str);
		if (text !== str) return text;
		return orig;
	}

	function b64encsafe(str) {
		return btoa(str).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, '')
	}

	function b64decsafe(str) {
		const orig = str;
		try {
			str = str.replace(/-/g, "+").replace(/_/g, "/");
			const pad = (4 - str.length % 4) % 4;
			if (pad) str += "=".repeat(pad);
			return atob(str);
		} catch (e) {
			return orig;
		}
	}

	if (typeof window.is_json !== "function") {
		window.is_json = function(str) {
			if (str == null) return false;
			try {
				const result = JSON.parse(String(str));
				return typeof result === 'object' && result !== null;
			} catch (e) {
				return false;
			}
		};
	}

	function parseNodeUrl(url) {
		let protocol = url.substring(0, url.indexOf("://")) + ":"
		// 使用 HTTPS 的默认端口 443，避免显式 :80 被 URL 归一化为空。
		let str = "https" + url.substring(url.indexOf("://"))
		const parsedUrl = new URL(str);
		var r = {
			hash: parsedUrl.hash, // #asd
			host: parsedUrl.host, // localhost:257
			hostname: parsedUrl.hostname, // localhost
			port: parsedUrl.port, // 257
			search: parsedUrl.search, // ?asd=asd
			passwd: parsedUrl.username || parsedUrl.password // username
		};
		return r;
	}

	function genQrcode(btn, urlname, sid) {
		const qrcodeDiv = document.getElementById("qrcode_div");
		const qrcodeElement = document.getElementById("qrcode");
		const s = document.getElementById(urlname + "-status");
		qrcodeDiv.style.display = "none";
		qrcodeElement.innerHTML = "";
		s.innerHTML = "";
		const url = buildUrl(btn, urlname, sid);
		if (!url) {
			return false;
		}
		// 二维码库计算多字节文本长度时会计入 3 字节的 BOM。
		const urlByteLength = new TextEncoder().encode(url).length;
		const qrByteLength = urlByteLength + (urlByteLength !== url.length ? 3 : 0);
		// 版本 40 在 H 级纠错和字节模式下最多容纳 1273 字节。
		if (qrByteLength <= 1273) {
			const qrcode = new QRCode(qrcodeElement, {
				width: 150,
				height: 150,
				correctLevel: QRCode.CorrectLevel.H
			});
			try {
				qrcode.makeCode(url);
				qrcodeDiv.style.display = null;
				return;
			} catch (error) {
				// 编码 Unicode 补充字符时，实际字节数可能超过二维码库的估算值。
				if (!error.message.startsWith("code length overflow.")) {
					throw error;
				}
				qrcodeElement.innerHTML = "";
			}
		}
		s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("qr_too_long") + "</span>";
		return false;
	}

	var _PW_SHARE_BOOL_KEYS = {
		tcp_fast_open: 1,
		plugin_enabled: 1,
		use_xhttp_extra: 1,
		tls: 1,
		reality: 1,
		tls_allowInsecure: 1,
		uot: 1,
		use_finalmask: 1,
		shadowtls: 1,
		shadowtls_utls: 1,
		naive_quic: 1,
		snell_reuse: 1,
		wireguard_amnezia: 1,
		utls: 1,
		ech: 1,
		tls_disable_sni: 1,
		warp_amnezia: 1,
		fast_open: 1,
		use_mldsa65Verify: 1
	};

	function buildUrl(btn, urlname, sid) {
		var opt = {
			base: "cbid." + urlname + "." + sid,
			get: function (optName) {
				var id = this.base + "." + optName;
				var obj = document.getElementsByName(id)[0] || document.getElementsByClassName(id)[0] || document.getElementById(id);
				return obj || null;
			},
			getlist: function (optName) {
				var id = this.base + "." + optName;
				var objs = document.getElementsByName(id);
				if (!objs || !objs.length) {
					objs = document.getElementsByClassName(id);
				}
				var ret = [];
				if (objs) {
					for (var i = 0; i < objs.length; i++) {
						ret[i] = objs[i].value;
					}
				}
				return ret;
			},
			rawTransportQuery: function (prefix) {
				const host = this.getlist(prefix + "tcp_guise_http_host").join(",");
				const path = this.getlist(prefix + "tcp_guise_http_path").join(",");
				return this.query("headerType", prefix + "tcp_guise")
					+ (host ? "&host=" + encodeURIComponent(host) : "")
					+ (path ? "&path=" + encodeURIComponent(path) : "");
			},
			query: function (param, src, default_value) {
				var obj = this.get(src);
				if (obj) {
					var ret = "&" + param + "=";
					if (obj.type === "checkbox") {
						return ret + (obj.checked === true ? "1" : "0");
					} else {
						var result = encodeURIComponent(obj.value);
						if (result == null || result.trim() == "") {
							if (default_value) {
								return ret + default_value;
							}
							return "";
						} else {
							return ret + result;
						}
					}
				}
				return "";
			}
		};
		return _buildUrlWithOpt(opt, false);
	}

	window.pwBuildShareUrlFromNode = function (nodeObj) {
		if (!nodeObj || typeof nodeObj !== "object" || !nodeObj.type) return "";
		var rawProto = String(nodeObj.protocol || "");
		if (rawProto.charAt(0) === "_" || String(nodeObj.hysteria2_realms || "") === "1") return "";
		var pfx = "";
		if (nodeObj.type === "Hysteria2") pfx = "hysteria2_";
		else if (nodeObj.type === "sing-box") pfx = "singbox_";
		else if (nodeObj.type === "Socks") pfx = "socks_";
		else if (nodeObj.type === "Naiveproxy") pfx = "naive_";

		function stripPfx(k) {
			if (pfx && k.indexOf(pfx) === 0) return k.slice(pfx.length);
			return k;
		}
		function resolveRaw(k) {
			if (Object.prototype.hasOwnProperty.call(nodeObj, k) && nodeObj[k] != null) return nodeObj[k];
			var sk = stripPfx(k);
			if (Object.prototype.hasOwnProperty.call(nodeObj, sk) && nodeObj[sk] != null) return nodeObj[sk];
			if (sk === "ss_method" && nodeObj.method != null) return nodeObj.method;
			if (sk === "transport" && nodeObj.type === "sing-box") return "tcp";
			if (sk === "masque_network" && rawProto === "masque" && nodeObj.masque_private_key == null && nodeObj.masque_network == null) return undefined;
			return undefined;
		}

		var dataOpt = {
			get: function (k) {
				var sk = stripPfx(k);
				var raw = resolveRaw(k);
				if (_PW_SHARE_BOOL_KEYS[sk]) {
					var on = (raw === "1" || raw === true || raw === 1);
					return { type: "checkbox", checked: on, value: on ? "1" : "0", _present: raw !== undefined && raw !== "" };
				}
				if (sk === "masque_network" && raw === undefined) return null;
				var valStr = "";
				if (Array.isArray(raw)) valStr = raw.join(",");
				else if (raw !== undefined && raw !== null) valStr = String(raw);
				return { type: "text", value: valStr, checked: (valStr === "1") };
			},
			getlist: function (k) {
				var raw = resolveRaw(k);
				if (Array.isArray(raw)) return raw.map(function (x) { return String(x == null ? "" : x); });
				if (typeof raw === "string" && raw.trim() !== "") return raw.split(/[\s,]+/).filter(Boolean);
				return [];
			},
			rawTransportQuery: function (prefix) {
				var host = this.getlist(prefix + "tcp_guise_http_host").join(",");
				var path = this.getlist(prefix + "tcp_guise_http_path").join(",");
				return this.query("headerType", prefix + "tcp_guise")
					+ (host ? "&host=" + encodeURIComponent(host) : "")
					+ (path ? "&path=" + encodeURIComponent(path) : "");
			},
			query: function (param, src, default_value) {
				var obj = this.get(src);
				if (!obj) return "";
				var ret = "&" + param + "=";
				if (obj.type === "checkbox") {
					if (!obj._present && !obj.checked) return "";
					return ret + (obj.checked === true ? "1" : "0");
				}
				var result = encodeURIComponent(obj.value);
				if (result == null || result.trim() === "") {
					return default_value ? (ret + default_value) : "";
				}
				return ret + result;
			}
		};
		try {
			return _buildUrlWithOpt(dataOpt, true) || "";
		} catch (e) {
			return "";
		}
	};

	function _buildUrlWithOpt(opt, silentMode) {
		var v_type = opt.get("type") ? opt.get("type").value : "";
		var v_alias = opt.get("remarks");

		var dom_prefix = null
		var protocol = ""
		if (v_type === "Hysteria2") {
			dom_prefix = "hysteria2_"
			protocol = "hysteria2"
		} else if (v_type === "sing-box") {
			dom_prefix = "singbox_"
		} else if (v_type === "Socks") {
			dom_prefix = "socks_"
		}
		var _address = ""
		if (dom_prefix && dom_prefix != null) {
			try {
				var v_server = opt.get(dom_prefix + "address");
				const ipv6Regex = /^(([0-9a-fA-F]{1,4}:){7,7}[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){1,7}:|([0-9a-fA-F]{1,4}:){1,6}:[0-9a-fA-F]{1,4}|([0-9a-fA-F]{1,4}:){1,5}(:[0-9a-fA-F]{1,4}){1,2}|([0-9a-fA-F]{1,4}:){1,4}(:[0-9a-fA-F]{1,4}){1,3}|([0-9a-fA-F]{1,4}:){1,3}(:[0-9a-fA-F]{1,4}){1,4}|([0-9a-fA-F]{1,4}:){1,2}(:[0-9a-fA-F]{1,4}){1,5}|[0-9a-fA-F]{1,4}:((:[0-9a-fA-F]{1,4}){1,6})|:((:[0-9a-fA-F]{1,4}){1,7}|:)|fe80:(:[0-9a-fA-F]{0,4}){0,4}%[0-9a-zA-Z]{1,}|::(ffff(:0{1,4}){0,1}:){0,1}((25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])\.){3,3}(25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])|([0-9a-fA-F]{1,4}:){1,4}:((25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9])\.){3,3}(25[0-5]|(2[0-4]|1{0,1}[0-9]){0,1}[0-9]))$/;
				if (ipv6Regex.test(v_server.value)) {
					_address = "[" + v_server.value + "]"
				} else {
					_address = v_server.value
				}
			} catch (e) {
			}
		}
		var url = null;
		if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "shadowsocks") {
			protocol = "ss"
			var v_port = opt.get(dom_prefix + "port");
			var v_method = opt.get(dom_prefix + "method") || opt.get(dom_prefix + "ss_method");
			var v_password = opt.get(dom_prefix + "password");

			url = b64encsafe(v_method.value + ":" + v_password.value) + "@" +
				_address + ":" +
				v_port.value + "/?";

			var shadow_tls;
			//生成SS Shadow-TLS 插件参数
			const generateShadowTLSBase64 = function(paramStr) {
				try {
					let obj = {};
					let list = paramStr.split(";");
					for (let i = 0; i < list.length; i++) {
						let kv = list[i].split("=");
						if (kv.length === 2) {
							let k = kv[0].trim(), v = kv[1].trim();
							let m = k.match(/^v(\d+)$/);
							if (m && v === "1") obj.version = m[1];
							else if (k === "passwd") obj.password = v;
							else obj[k] = v;
						}
					}
					return b64encsafe(JSON.stringify(obj));
				} catch (e) {
					return "";
				}
			}

			var params = "";

			opt.get(dom_prefix + "tcp_fast_open")?.checked && (params += "&tfo=1");

			var v_plugin_dom = opt.get(dom_prefix + "plugin");
			if (opt.get(dom_prefix + "plugin_enabled")?.checked && v_plugin_dom) {
				var v_plugin = v_plugin_dom.value;
				if (v_plugin && v_plugin != "none") {
					if (v_plugin == "simple-obfs" || v_plugin == "obfs-local") {
						v_plugin = "obfs-local";
					}
					var v_plugin_opts = opt.get(dom_prefix + "plugin_opts").value;
					if (v_plugin_opts && v_plugin_opts != "") {
						v_plugin += ";" + v_plugin_opts;
					}
					params += "&plugin=" + encodeURIComponent(v_plugin);

					if (v_plugin_dom.value == "shadow-tls" && v_plugin_opts && v_plugin_opts != "") {
						params = "shadow-tls=" + generateShadowTLSBase64(v_plugin_opts);
						shadow_tls = 1;
					}
				}
			} else if (v_type === "sing-box") {
				var v_transport = opt.get(dom_prefix + "transport").value;
				if (v_transport === "ws") {
					params += opt.query("host", dom_prefix + "ws_host");
					params += opt.query("path", dom_prefix + "ws_path");
				} else if (v_transport === "http") {
					params += opt.query("host", dom_prefix + "http_host");
					params += opt.query("path", dom_prefix + "http_path");
				} else if (v_transport === "raw" || v_transport === "tcp") {
					v_transport = "tcp";
					params += opt.rawTransportQuery(dom_prefix);
				} else if (v_transport === "mkcp") {
					v_transport = "kcp";
					params += opt.query("headerType", dom_prefix + "mkcp_guise");
					params += opt.query("seed", dom_prefix + "mkcp_seed");
				} else if (v_transport === "quic") {
					params += opt.query("headerType", dom_prefix + "quic_guise");
					params += opt.query("key", dom_prefix + "quic_key");
					params += opt.query("quicSecurity", dom_prefix + "quic_security");
				} else if (v_transport === "grpc") {
					params += opt.query("path", dom_prefix + "grpc_serviceName");
					params += opt.query("serviceName", dom_prefix + "grpc_serviceName");
					params += opt.query("mode", dom_prefix + "grpc_mode");
				} else if (v_transport === "xhttp") {
					params += opt.query("host", dom_prefix + "xhttp_host");
					params += opt.query("path", dom_prefix + "xhttp_path");
					params += opt.query("mode", dom_prefix + "xhttp_mode");
					if (opt.get(dom_prefix + "use_xhttp_extra")?.checked) {
						params += opt.query("extra", dom_prefix + "xhttp_extra");
					}
				}
				params += "&type=" + v_transport;

				if (opt.get(dom_prefix + "tls")?.checked) {
					var v_security = "tls";
					if (opt.get(dom_prefix + "fingerprint") && opt.get(dom_prefix + "fingerprint").value != "") {
						let v_fp = opt.get(dom_prefix + "fingerprint").value;
						params += "&fp=" + v_fp;
					}
					if (opt.get(dom_prefix + "reality") && opt.get(dom_prefix + "reality").checked) {
						v_security = "reality";
						params += opt.query("pbk", dom_prefix + "reality_publicKey");
						params += opt.query("sid", dom_prefix + "reality_shortId");
						params += opt.query("spx", dom_prefix + "reality_spiderX");
						params += opt.query("pqv", dom_prefix + "reality_mldsa65Verify");
					}
					params += "&security=" + v_security;
					params += opt.query("alpn", dom_prefix + "alpn");
					params += opt.query("sni", dom_prefix + "tls_serverName");
					params += opt.query("allowinsecure", dom_prefix + "tls_allowInsecure");
					params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
					params += opt.query("vcn", dom_prefix + "tls_CertByName");
					params += opt.query("ech", dom_prefix + "ech_config");
				}

				opt.get(dom_prefix + "uot")?.checked && (params += "&udp=1");
				if (opt.get(dom_prefix + "use_finalmask")?.checked) {
					params += opt.query("fm", dom_prefix + "finalmask");
				}

				if (opt.get(dom_prefix + "shadowtls")?.checked) {
					let st_plugin_str = "";
					let st_version = opt.get(dom_prefix + "shadowtls_version")?.value;
					if (st_version) st_plugin_str += "v" + st_version + "=1;";
					let st_password = opt.get(dom_prefix + "shadowtls_password")?.value;
					if (st_password) st_plugin_str += "passwd=" + st_password +";";
					let st_host = opt.get(dom_prefix + "shadowtls_serverName")?.value;
					if (st_host) st_plugin_str += "host=" + st_host +";";
					if (opt.get(dom_prefix + "shadowtls_utls")?.checked) {
						let st_fingerprint = opt.get(dom_prefix + "shadowtls_fingerprint")?.value;
						if (st_fingerprint) st_plugin_str += "fingerprint=" + st_fingerprint;
					}
					params = "shadow-tls=" + generateShadowTLSBase64(st_plugin_str);
					shadow_tls = 1;
				}
			}

			if (shadow_tls) {
				url = b64encsafe(v_method.value + ":" + v_password.value + "@" +
					_address + ":" +
					v_port.value) + "?";
			} else {
				params += "&group="
			}
			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;

		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "vmess") {
			protocol = "vmess";
			var info = {};
			info.v = "2";
			info.ps = v_alias.value;
			info.add = opt.get(dom_prefix + "address").value;
			//info.add = _address;
			info.port = opt.get(dom_prefix + "port").value;
			info.id = opt.get(dom_prefix + "uuid").value;

			var v_transport = opt.get(dom_prefix + "transport").value;
			if (v_transport === "ws") {
				info.host = opt.get(dom_prefix + "ws_host").value;
				info.path = opt.get(dom_prefix + "ws_path").value;
			} else if (v_transport === "http") {
				info.host = opt.get(dom_prefix + "http_host")?.value ?? "";
				info.path = opt.get(dom_prefix + "http_path")?.value ?? "";
			} else if (v_transport === "raw" || v_transport === "tcp") {
				v_transport = "tcp";
				info.type = opt.get(dom_prefix + "tcp_guise").value;
				if (info.type === "http") {
					info.host = opt.getlist(dom_prefix + "tcp_guise_http_host").join(",");
					info.path = opt.getlist(dom_prefix + "tcp_guise_http_path").join(",");
				}
			} else if (v_transport === "mkcp") {
				v_transport = "kcp";
				info.type = opt.get(dom_prefix + "mkcp_guise").value;
				info.seed = opt.get(dom_prefix + "mkcp_seed").value;
			} else if (v_transport === "quic") {
				info.type = opt.get(dom_prefix + "quic_guise")?.value;
				info.key = opt.get(dom_prefix + "quic_key")?.value;
				info.security = opt.get(dom_prefix + "quic_security")?.value;
			} else if (v_transport === "grpc") {
				info.path = opt.get(dom_prefix + "grpc_serviceName")?.value || "";
			} else if (v_transport === "xhttp") {
				info.host = opt.get(dom_prefix + "xhttp_host")?.value || "";
				info.path = opt.get(dom_prefix + "xhttp_path")?.value || "";
				info.mode = opt.get(dom_prefix + "xhttp_mode")?.value || "auto";
				if (opt.get(dom_prefix + "use_xhttp_extra")?.checked) {
					var _vx_ex = opt.get(dom_prefix + "xhttp_extra")?.value;
					if (_vx_ex) info.extra = _vx_ex;
				}
			}
			info.net = v_transport;

			info.scy = opt.get(dom_prefix + "security")?.value || "auto";
			if (!info.security) info.security = info.scy;
			if (opt.get(dom_prefix + "tls")?.checked) {
				var v_security = "tls";
				info.tls = "tls";
				info.sni = opt.get(dom_prefix + "tls_serverName")?.value || "";
				info.alpn = opt.get(dom_prefix + "alpn")?.value;
				if (info.alpn === "default") info.alpn = undefined;
				info.fp = opt.get(dom_prefix + "fingerprint")?.value;
				info.pcs = opt.get(dom_prefix + "tls_pinSHA256")?.value;
				opt.get(dom_prefix + "tls_allowInsecure")?.checked && (info.insecure = "1");
			}

			opt.get(dom_prefix + "tcp_fast_open")?.checked && (info.tfo = "1");
			if (opt.get(dom_prefix + "use_finalmask")?.checked) {
				info.fm = opt.get(dom_prefix + "finalmask")?.value || "";
				if (info.fm) info.fm = encodeURI(info.fm);
			}

			url = b64EncodeUnicode(JSON.stringify(info));
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "vless") {
			protocol = "vless";
			var v_password = opt.get(dom_prefix + "uuid");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_password.value) +
				"@" + _address +
				":" + v_port.value + "?";

			var params = "";
			var v_transport = opt.get(dom_prefix + "transport").value;
			if (v_transport === "ws") {
				params += opt.query("host", dom_prefix + "ws_host");
				params += opt.query("path", dom_prefix + "ws_path");
			} else if (v_transport === "http") {
				params += opt.query("host", dom_prefix + "http_host");
				params += opt.query("path", dom_prefix + "http_path");
			} else if (v_transport === "raw" || v_transport === "tcp") {
				v_transport = "tcp";
				params += opt.rawTransportQuery(dom_prefix);
			} else if (v_transport === "mkcp") {
				v_transport = "kcp";
				params += opt.query("headerType", dom_prefix + "mkcp_guise");
				params += opt.query("seed", dom_prefix + "mkcp_seed");
			} else if (v_transport === "quic") {
				params += opt.query("headerType", dom_prefix + "quic_guise");
				params += opt.query("key", dom_prefix + "quic_key");
				params += opt.query("quicSecurity", dom_prefix + "quic_security");
			} else if (v_transport === "grpc") {
				params += opt.query("path", dom_prefix + "grpc_serviceName");
				params += opt.query("serviceName", dom_prefix + "grpc_serviceName");
				params += opt.query("mode", dom_prefix + "grpc_mode");
			} else if (v_transport === "xhttp") {
				params += opt.query("host", dom_prefix + "xhttp_host");
				params += opt.query("path", dom_prefix + "xhttp_path");
				params += opt.query("mode", dom_prefix + "xhttp_mode");
				if (opt.get(dom_prefix + "use_xhttp_extra")?.checked) {
					params += opt.query("extra", dom_prefix + "xhttp_extra");
				}
			} else if (v_transport === "httpupgrade") {
				v_transport = "httpupgrade";
				params += opt.query("host", dom_prefix + "httpupgrade_host");
				params += opt.query("path", dom_prefix + "httpupgrade_path");
			}
			params += "&type=" + v_transport;

			var _venc = opt.get(dom_prefix + "encryption");
			var _venc_val = (_venc && _venc.value) ? _venc.value : "none";
			params += "&encryption=" + encodeURIComponent(_venc_val);

			if (opt.get(dom_prefix + "tls").checked) {
				var v_security = "tls";
				if (opt.get(dom_prefix + "fingerprint") && opt.get(dom_prefix + "fingerprint").value != "") {
					let v_fp = opt.get(dom_prefix + "fingerprint").value;
					params += "&fp=" + v_fp;
				}
				if (opt.get(dom_prefix + "reality") && opt.get(dom_prefix + "reality").checked) {
					v_security = "reality";
					params += opt.query("pbk", dom_prefix + "reality_publicKey");
					params += opt.query("sid", dom_prefix + "reality_shortId");
					params += opt.query("spx", dom_prefix + "reality_spiderX");
					params += opt.query("pqv", dom_prefix + "reality_mldsa65Verify");
				}
				if (opt.get(dom_prefix + "flow") && opt.get(dom_prefix + "flow").value) {
					let v_flow = opt.get(dom_prefix + "flow").value;
					params += "&flow=" + v_flow;
				}
				params += "&security=" + v_security;
				params += opt.query("alpn", dom_prefix + "alpn");
				params += opt.query("sni", dom_prefix + "tls_serverName");
				params += opt.query("allowinsecure", dom_prefix + "tls_allowInsecure");
				params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
				params += opt.query("vcn", dom_prefix + "tls_CertByName");
				params += opt.query("ech", dom_prefix + "ech_config");
			}

			opt.get(dom_prefix + "tcp_fast_open")?.checked && (params += "&tfo=1");
			if (opt.get(dom_prefix + "use_finalmask")?.checked) {
				params += opt.query("fm", dom_prefix + "finalmask");
			}

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "trojan") {
			protocol = "trojan"
			var v_password = opt.get(dom_prefix + "password");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_password.value) +
				"@" + _address +
				":" + v_port.value + "/?";
			var params = "";
			var v_transport = opt.get(dom_prefix + "transport").value;
			if (v_transport === "ws") {
				params += opt.query("host", dom_prefix + "ws_host");
				params += opt.query("path", dom_prefix + "ws_path");
			} else if (v_transport === "http") {
				params += opt.query("host", dom_prefix + "http_host");
				params += opt.query("path", dom_prefix + "http_path");
			} else if (v_transport === "raw" || v_transport === "tcp") {
				v_transport = "tcp";
				params += opt.rawTransportQuery(dom_prefix);
			} else if (v_transport === "mkcp") {
				v_transport = "kcp";
				params += opt.query("headerType", dom_prefix + "mkcp_guise");
				params += opt.query("seed", dom_prefix + "mkcp_seed");
			} else if (v_transport === "quic") {
				params += opt.query("headerType", dom_prefix + "quic_guise");
				params += opt.query("key", dom_prefix + "quic_key");
				params += opt.query("quicSecurity", dom_prefix + "quic_security");
			} else if (v_transport === "grpc") {
				params += opt.query("path", dom_prefix + "grpc_serviceName");
				params += opt.query("serviceName", dom_prefix + "grpc_serviceName");
				params += opt.query("mode", dom_prefix + "grpc_mode");
			} else if (v_transport === "xhttp") {
				params += opt.query("host", dom_prefix + "xhttp_host");
				params += opt.query("path", dom_prefix + "xhttp_path");
				params += opt.query("mode", dom_prefix + "xhttp_mode");
				if (opt.get(dom_prefix + "use_xhttp_extra")?.checked) {
					params += opt.query("extra", dom_prefix + "xhttp_extra");
				}
			} else if (v_transport === "httpupgrade") {
				params += opt.query("host", dom_prefix + "httpupgrade_host");
				params += opt.query("path", dom_prefix + "httpupgrade_path");
			}
			params += "&type=" + v_transport;

			var v_security = "none";
			if (opt.get(dom_prefix + "tls").checked) {
				v_security = "tls";
				if (opt.get(dom_prefix + "fingerprint") && opt.get(dom_prefix + "fingerprint").value != "") {
					let v_fp = opt.get(dom_prefix + "fingerprint").value;
					params += "&fp=" + v_fp;
				}
				if (opt.get(dom_prefix + "reality") && opt.get(dom_prefix + "reality").checked) {
					v_security = "reality";
					params += opt.query("pbk", dom_prefix + "reality_publicKey");
					params += opt.query("sid", dom_prefix + "reality_shortId");
					params += opt.query("spx", dom_prefix + "reality_spiderX");
					params += opt.query("pqv", dom_prefix + "reality_mldsa65Verify");
				}
				params += opt.query("alpn", dom_prefix + "alpn");
				params += opt.query("sni", dom_prefix + "tls_serverName");
				params += opt.query("allowinsecure", dom_prefix + "tls_allowInsecure");
				params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
				params += opt.query("vcn", dom_prefix + "tls_CertByName");
				params += opt.query("ech", dom_prefix + "ech_config");
			}
			params += "&security=" + v_security;

			opt.get(dom_prefix + "tcp_fast_open")?.checked && (params += "&tfo=1");
			if (opt.get(dom_prefix + "use_finalmask")?.checked) {
				params += opt.query("fm", dom_prefix + "finalmask");
			}

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if ((v_type === "Hysteria2") || ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "hysteria2")) {
			protocol = "hysteria2"
			var v_port = opt.get(dom_prefix + "port");
			var params = "";
			params += opt.query("sni", dom_prefix + "tls_serverName");
			params += opt.query("insecure", dom_prefix + "tls_allowInsecure");
			params += opt.query("pinSHA256", dom_prefix + "tls_pinSHA256");
			params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
			params += opt.query("vcn", dom_prefix + "tls_CertByName");
			params += opt.query("ech", dom_prefix + "ech_config");

			var v_password = null;

			if (v_type === "Hysteria2") {
				v_password = opt.get("hysteria2_auth_password");
				var dom_obfs_type = opt.get("hysteria2_obfs_type");
				if (dom_obfs_type && dom_obfs_type.value != "") {
					params += opt.query("obfs", "hysteria2_obfs_type");
					params += opt.query("obfs-password", "hysteria2_obfs_password");
					if (dom_obfs_type.value === "gecko") {
						params += opt.query("minPacketSize", "hysteria2_obfs_MinPacketSize");
						params += opt.query("maxPacketSize", "hysteria2_obfs_MaxPacketSize");
					}
				}
				params += opt.query("mport", "hysteria2_hop");
			} else {
				v_password = opt.get(dom_prefix + "hysteria2_auth_password");
				var dom_obfs_type = opt.get(dom_prefix + "hysteria2_obfs_type");
				if (dom_obfs_type && dom_obfs_type.value != "") {
					params += opt.query("obfs", dom_prefix + "hysteria2_obfs_type");
					params += opt.query("obfs-password", dom_prefix + "hysteria2_obfs_password");
					if (dom_obfs_type.value === "gecko") {
						params += opt.query("minPacketSize", dom_prefix + "hysteria2_obfs_MinPacketSize");
						params += opt.query("maxPacketSize", dom_prefix + "hysteria2_obfs_MaxPacketSize");
					}
				}
				params += opt.query("mport", dom_prefix + "hysteria2_hop");
				if (opt.get(dom_prefix + "use_finalmask")?.checked) {
					params += opt.query("fm", dom_prefix + "finalmask");
				}
			}
			params = params.replace(/^&/, "");
			url =
				_address + ":" +
				(v_port.value || "443") + "?" +
				params +
				"#" + encodeURIComponent(v_alias.value);
			if (v_password) {
				url = encodeURIComponent(v_password.value) + "@" + url
			}
		} else if (v_type === "sing-box" && opt.get(dom_prefix + "protocol").value === "tuic") {
			protocol = "tuic";
			var v_username = opt.get(dom_prefix + "uuid");
			var v_password = opt.get(dom_prefix + "password");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_username.value) +
				":" + encodeURIComponent(v_password.value) +
				"@" + _address +
				":" + v_port.value + "?";

			var params = "";
			params += opt.query("sni", dom_prefix + "tls_serverName");
			params += opt.query("disable_sni", dom_prefix + "tls_disable_sni");
			params += opt.query("alpn", dom_prefix + "tuic_alpn");
			params += opt.query("congestion_control", dom_prefix + "tuic_congestion_control");
			params += opt.query("udp_relay_mode", dom_prefix + "tuic_udp_relay_mode");
			params += opt.query("allowinsecure", dom_prefix + "tls_allowInsecure");
			params += opt.query("pcs", dom_prefix + "tls_pinSHA256");

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if (v_type === "sing-box" && opt.get(dom_prefix + "protocol").value === "anytls") {
			protocol = "anytls";
			var v_password = opt.get(dom_prefix + "password");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_password.value) +
				"@" + _address +
				":" + v_port.value + "?";

			var params = "";
			if (opt.get(dom_prefix + "tls").checked) {
				var v_security = "tls";
				if (opt.get(dom_prefix + "fingerprint") && opt.get(dom_prefix + "fingerprint").value != "") {
					let v_fp = opt.get(dom_prefix + "fingerprint").value;
					params += "&fp=" + v_fp;
				}
				if (opt.get(dom_prefix + "reality") && opt.get(dom_prefix + "reality").checked) {
					v_security = "reality";
					params += opt.query("pbk", dom_prefix + "reality_publicKey");
					params += opt.query("sid", dom_prefix + "reality_shortId");
				}
				params += "&security=" + v_security;
				params += opt.query("alpn", dom_prefix + "alpn");
				params += opt.query("sni", dom_prefix + "tls_serverName");
				params += opt.query("insecure", dom_prefix + "tls_allowInsecure");
				params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
			}

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if (v_type === "sing-box" && opt.get(dom_prefix + "protocol").value === "naive") {
			protocol = "naive+https";
			var v_username = opt.get(dom_prefix + "username");
			var v_password = opt.get(dom_prefix + "password");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_username.value) +
				":" + encodeURIComponent(v_password.value) +
				"@" + _address +
				":" + v_port.value + "?";

			var params = "security=tls";
			params += opt.query("sni", dom_prefix + "tls_serverName");
			params += opt.query("insecure-concurrency", dom_prefix + "naive_insecure_concurrency");
			params += opt.query("ech", dom_prefix + "ech_config");
			params += opt.query("uot", dom_prefix + "uot");
			if (opt.get(dom_prefix + "naive_quic")?.checked) {
				protocol = "naive+quic";
				params += opt.query("congestion_control", dom_prefix + "naive_congestion_control");
			}

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if (v_type === "sing-box" && opt.get(dom_prefix + "protocol").value === "snell") {
			protocol = "snell";
			var v_userkey = opt.get(dom_prefix + "password");
			var v_psk = opt.get(dom_prefix + "snell_psk");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_psk.value) +
				"@" + _address +
				":" + v_port.value + "?";

			var params = "psk=" + encodeURIComponent(v_psk.value);
			if (v_userkey.value !== "") {
				params += "&userkey=" + encodeURIComponent(v_userkey.value);
			}
			params += opt.query("version", dom_prefix + "snell_version");
			if (opt.get(dom_prefix + "snell_version").value === '4') {
				params += opt.query("obfs", dom_prefix + "snell_obfs_mode");
				params += opt.query("obfs-host", dom_prefix + "snell_obfs_host");
			} else {
				params += opt.query("mode", dom_prefix + "snell_mode");
			}
			params += opt.query("reuse", dom_prefix + "snell_reuse");

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "wireguard") {
			protocol = "wireguard";
			var v_password = opt.get(dom_prefix + "wireguard_secret_key");
			var v_port = opt.get(dom_prefix + "port");
			url = encodeURIComponent(v_password.value) +
				"@" + _address +
				":" + v_port.value + "?";

			var params = "";
			params += opt.query("publickey", dom_prefix + "wireguard_public_key");
			params += opt.query("presharedkey", dom_prefix + "wireguard_preSharedKey");
			var addresses = opt.getlist(dom_prefix + "wireguard_local_address").map(value => value.trim()).filter(Boolean);
			params += "&address=" + encodeURIComponent(addresses.join(","));
			params += opt.query("reserved", dom_prefix + "wireguard_reserved");
			params += opt.query("mtu", dom_prefix + "wireguard_mtu");
			params += opt.query("persistent-keepalive", dom_prefix + "wireguard_keepAlive");
			if (opt.get(dom_prefix + "wireguard_amnezia")?.checked) {
				params += "&awg=1";
				["jc","jmin","jmax","s1","s2","s3","s4","h1","h2","h3","h4","i1"].forEach(function(k) {
					params += opt.query(k, dom_prefix + "amnezia_" + k);
				});
			}

			params += "#" + encodeURIComponent(v_alias.value);
			if (params[0] == "&") {
				params = params.substring(1);
			}
			url += params;
		} else if (v_type === "Socks" || ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "socks")) {
			protocol = "socks";
			var v_username = opt.get(dom_prefix + "username");
			var v_password = opt.get(dom_prefix + "password");
			var v_port = opt.get(dom_prefix + "port");
			url = _address + ":" + v_port.value;
			if (v_username.value || v_password.value) {
				url = b64encutf8safe(v_username.value + ":" + v_password.value) + "@" + url;
			}
			var params = "";
			params += opt.query("uot", dom_prefix + "uot");
			params += opt.query("tfo", dom_prefix + "tcp_fast_open");
			if (params) {
				url += "?" + params.substring(1);
			}
			url += "#" + encodeURIComponent(v_alias.value);
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "http") {
			protocol = opt.get(dom_prefix + "tls").checked ? "https" : "http";
			var v_username = opt.get(dom_prefix + "username");
			var v_password = opt.get(dom_prefix + "password");
			var v_port = opt.get(dom_prefix + "port");
			url = _address + ":" + v_port.value;
			if (v_username.value || v_password.value) {
				url = encodeURIComponent(v_username.value) + ":" + encodeURIComponent(v_password.value) + "@" + url;
			}
			var params = "";
			if (protocol === "https") {
				params += opt.query("sni", dom_prefix + "tls_serverName");
				params += opt.query("alpn", dom_prefix + "alpn");
				params += opt.query("insecure", dom_prefix + "tls_allowInsecure");
				params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
				params += opt.query("vcn", dom_prefix + "tls_CertByName");
				if (opt.get(dom_prefix + "utls")?.checked) {
					params += opt.query("fp", dom_prefix + "fingerprint");
				}
				if (opt.get(dom_prefix + "ech")?.checked) {
					params += opt.query("ech", dom_prefix + "ech_config");
				}
			}
			params += opt.query("tfo", dom_prefix + "tcp_fast_open");
			if (params) {
				url += "?" + params.substring(1);
			}
			url += "#" + encodeURIComponent(v_alias.value);
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "masque") {
			protocol = "masque";
			var v_mnet = opt.get(dom_prefix + "masque_network");
			if (v_mnet) {
				var v_mpk = opt.get(dom_prefix + "masque_private_key")?.value || "";
				var v_mport = opt.get(dom_prefix + "port")?.value || "";
				var m_host = _address || "auto";
				url = (v_mpk ? (encodeURIComponent(v_mpk) + "@") : "") + m_host + ((m_host !== "auto" && v_mport) ? (":" + v_mport) : "");
				var params = "network=" + encodeURIComponent(v_mnet.value || "h3");
				params += opt.query("license", dom_prefix + "masque_license");
				params += opt.query("sni", dom_prefix + "tls_serverName");
				params += opt.query("insecure", dom_prefix + "tls_allowInsecure");
				url += "?" + params + "#" + encodeURIComponent(v_alias.value);
			} else {
				var v_username = opt.get(dom_prefix + "username");
				var v_password = opt.get(dom_prefix + "password");
				var v_port = opt.get(dom_prefix + "port");
				url = _address + ":" + v_port.value;
				var params = "security=tls&type=masque";
				if (v_username?.value || v_password?.value) {
					url = encodeURIComponent(v_username?.value || "") + ":" + encodeURIComponent(v_password?.value || "") + "@" + url;
				}
				params += opt.query("path", dom_prefix + "masque_path");
				params += opt.query("sni", dom_prefix + "tls_serverName");
				params += opt.query("pcs", dom_prefix + "tls_pinSHA256");
				params += "&alpn=h3";
				params += opt.query("insecure", dom_prefix + "tls_allowInsecure");
				params += opt.query("disable_sni", dom_prefix + "tls_disable_sni");
				if (opt.get(dom_prefix + "ech")?.checked) {
					params += opt.query("ech", dom_prefix + "ech_config");
				}
				var headers = {};
				var user_agent = opt.get(dom_prefix + "user_agent")?.value || "";
			if (user_agent) headers["user-agent"] = user_agent;
				for (var line of (opt.get(dom_prefix + "masque_headers")?.value || "").split(/[\r\n]+/)) {
					var index = line.indexOf(':');
					if (index > 0) headers[line.substr(0, index).trim().toLowerCase()] = line.substr(index + 1).trim();
				}
				if (Object.keys(headers).length) {
					params += "&headers=" + encodeURIComponent(JSON.stringify(headers));
				}
				url += "?" + params + "#" + encodeURIComponent(v_alias.value);
			}
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "warp") {
			protocol = "warp";
			var v_wpk = opt.get(dom_prefix + "warp_private_key")?.value || "";
			var v_wport = opt.get(dom_prefix + "port")?.value || "";
			var w_host = _address || "auto";
			url = (v_wpk ? (encodeURIComponent(v_wpk) + "@") : "") + w_host + ((w_host !== "auto" && v_wport) ? (":" + v_wport) : "");
			var params = "";
			params += opt.query("license", dom_prefix + "warp_license");
			params += opt.query("keepalive", dom_prefix + "wireguard_keepAlive");
			if (opt.get(dom_prefix + "warp_amnezia")?.checked) {
				params += "&awg=1";
				["jc","jmin","jmax","i1"].forEach(function(k) {
					params += opt.query(k, dom_prefix + "amnezia_" + k);
				});
			}
			if (params) url += "?" + params.substring(1);
			url += "#" + encodeURIComponent(v_alias.value);
		} else if ((v_type === "sing-box") && opt.get(dom_prefix + "protocol").value === "mieru") {
			protocol = "mieru";
			var v_mu = opt.get(dom_prefix + "username")?.value || "";
			var v_mp = opt.get(dom_prefix + "password")?.value || "";
			var v_prt = opt.get(dom_prefix + "port")?.value || "443";
			url = encodeURIComponent(v_mu) + ":" + encodeURIComponent(v_mp) + "@" + _address + ":" + v_prt;
			var params = "";
			params += opt.query("transport", dom_prefix + "mieru_transport");
			params += opt.query("port-range", dom_prefix + "mieru_port_range");
			params += opt.query("multiplexing", dom_prefix + "mieru_multiplexing");
			params += opt.query("handshake-mode", dom_prefix + "mieru_handshake_mode");
			if (params) url += "?" + params.substring(1);
			url += "#" + encodeURIComponent(v_alias.value);
		}

		if (url) {
			url = protocol.toLowerCase() + "://" + url;
			return url;
		} else if (!silentMode) {
			alert(_lsmI18n("unsupported_scheme") + " " + v_type);
		}
		return false;
	}

	function exportUrl(btn, urlname, sid) {
		var url = buildUrl(btn, urlname, sid);
		if (url) {
			var textarea = document.createElement("textarea");
			textarea.textContent = url;
			textarea.style.position = "fixed";
			document.body.appendChild(textarea);
			textarea.select();
			try {
				var s = document.getElementById(urlname + "-status");
				if (!s) {
					alert("Never");
					return false;
				}
				document.execCommand("copy"); // Security exception may be thrown by some browsers.
				s.innerHTML = "<span class='pw-text-ok'>" + _lsmI18n("copy_ok") + "</span>";
			} catch (ex) {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("copy_fail") + "</span>";
			} finally {
				document.body.removeChild(textarea);
			}
		}
	}

	function unbracketIP(server) {
		if (!server) return '';
		return server.replace(/^\[/, '').replace(/\]$/, '');
	}

	function tofromUrl(btn) {
		let link = prompt(_lsmI18n('paste_here'), '');
		if (link === null || link === "") {
			return false;
		}
		return fromUrl(link);
	}

	function fromUrl(link, from_cache) {
		if (!link) {
			return false;
		}
		const s = document.getElementById((_lsmCfg().option || "link_share") + "-status");
		if (!s) {
			alert("Never");
			return false;
		}
		s.innerHTML = "";

		const current_type = _lsmCfg().current_type || '';
		let switch_type = null;

		const opt = {
			base: "cbid." + (_lsmCfg().config || "kwall") + "." + (_lsmCfg().sid || ""),
			get: function (opt) {
				return getOption(_lsmCfg().config || "kwall", _lsmCfg().sid || "", opt);
			},
			setRawHttp: function (prefix, host, path) {
				for (const [field, value] of [["host", host], ["path", path]]) {
					const name = prefix + "tcp_guise_http_" + field;
					const values = typeof value === "string" ? value.split(",") : value;
					const entries = (Array.isArray(values) ? values : [])
						.map(item => typeof item === "string" ? item.trim() : "").filter(Boolean);
					for (const list of document.querySelectorAll(".cbi-dynlist")) {
						const label = list.closest(".cbi-value")?.querySelector("label.cbi-value-title");
						if (label?.getAttribute("for") === this.base + "." + name) {
							L.dom.callClassMethod(list, "setValue", entries);
							list.dispatchEvent(new Event("change", { bubbles: true }));
							break;
						}
					}
				}
			},
			set: function (opt, val) {
				if (!switch_type && opt == "type" && current_type != val) {
					switch_type = val;
					return;
				}
				var obj;
				obj = this.get(opt);
				if (obj) {
					if (obj.type === 'checkbox') {
						obj.checked = val;
					} else {
						obj.value = val;
						if (obj.combobox) {
							obj.combobox.value = val;
						}

						var list = obj.getElementsByTagName("li");
						if (list.length > 0) {
							for (var i = 0; i < list.length; i++) {
								var li = list[i];
								var data = li.getAttribute("data-value");
								li.removeAttribute("selected");
								li.removeAttribute("display");
								if (data && data == val) {
									li.setAttribute("selected", true);
									li.setAttribute("display", "0");
								}
							}
							var input = document.getElementsByName(obj.id)[0];
							if (input) {
								input.value = val;
							} else {
								var input = document.createElement("input");
								input.setAttribute("type", "hidden");
								input.setAttribute("name", obj.id);
								input.setAttribute("value", val);
								obj.appendChild(input);
							}
						}
					}
					try {
						obj.dispatchEvent(new Event("change", { bubbles: true, cancelable: true }));
					} catch (err) {}
				} else {
					// debug set option omitted
					// Processing DynamicList
					var fullName = this.base + '.' + opt;
					var lists = document.querySelectorAll('.cbi-dynlist');
					for (var i = 0; i < lists.length; i++) {
						var parent = lists[i].closest('.cbi-value');
						if (!parent) continue;
						// Try to extract fullName from the label's for attribute.
						var label = parent.querySelector('label.cbi-value-title');
						var labelFor = label?.getAttribute('for');
						if (labelFor === fullName) {
							var input = lists[i].querySelector('input[type="text"]');
							var addBtn = lists[i].querySelector('.cbi-button-add');
							if (input && addBtn) {
								input.value = val;
								addBtn.click();
							}
							break;
						}
					}
				}
			}
		}

		link = link.split(/\r\n|\r|\n/, 1)[0];
		link = link.replace(/&amp;/gi, '&').replace(/\s*#\s*/, '#').trim();  //一些奇葩的链接用"&amp;"当做"&"，"#"前后带空格
		const link_split = link.split('://');
		const link_type = link_split[0];

		let dom_prefix = null;

		if (link_type === "ss") {
			var url0 = link_split[1] || "";
			param = "";

			var ploc = url0.indexOf("#");
			if (ploc >= 0) {
				param = url0.substr(ploc + 1);
				url0 = url0.substr(0, ploc);
			}

			var queryIndex = (url0 = url0.replace('/?', '?')).indexOf("?");
			var queryStr = "";
			if (queryIndex >= 0) {
				queryStr = url0.substr(queryIndex + 1);
				url0 = url0.substr(0, queryIndex);
			}
			var queryParam = {};
			queryParam = Object.fromEntries(new URLSearchParams(queryStr));

			var server, port, method, password, plugin, pluginOpts;
			var sipIndex = url0.lastIndexOf("@");
			if (sipIndex !== -1) {
				// SIP002 base64(method:pass)@host:port OR plain method:pass@host:port (protect '+' in SS2022 PSK)
				var rawUserPart = decodeURIComponent(url0.substr(0, sipIndex).replace(/\+/g, "%2B"));
				var userInfo = rawUserPart.indexOf(":") !== -1 ? rawUserPart : b64decsafe(rawUserPart);
				var temp = url0.substr(sipIndex + 1).replace(/\/.*$/, "");
				var colonIdx = temp.lastIndexOf(":");
				server = colonIdx > 0 ? temp.slice(0, colonIdx) : temp;
				port = colonIdx > 0 ? temp.slice(colonIdx + 1) : "";
				var userInfoSplitIndex = userInfo.indexOf(":");
				if (userInfoSplitIndex !== -1) {
					method = userInfo.substr(0, userInfoSplitIndex);
					password = userInfo.substr(userInfoSplitIndex + 1);
				} else {
					password = url0.substr(0, sipIndex);  //一些链接用明文uuid做密码
				}
			} else {
				// base64(method:pass@host:port)
				var sstr = b64decsafe(decodeURIComponent(url0));
				var m2022 = sstr.match(/^([^:]+):([^:]+):([^@]+)@([^:]+):(\d+)$/);
				var mNormal = sstr.match(/^([^:]+):([^@]+)@([^:]+):(\d+)$/);
				if (m2022) {
					method = m2022[1];
					password = m2022[2] + ":" + m2022[3];
					server = m2022[4];
					port = m2022[5];
				} else if (mNormal) {
					method = mNormal[1];
					password = mNormal[2];
					server = mNormal[3];
					port = mNormal[4];
				}
			}

			if (queryParam.plugin) {
				var pluginParams = decodeURIComponent(queryParam.plugin).split(";");
				plugin = pluginParams.shift();
				pluginOpts = pluginParams.join(";");
			}

			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
				opt.set(dom_prefix + 'protocol', "shadowsocks");
			} else {
				return;
			}

			const _method = (method || "none").trim().toLowerCase();
			const mapping = {
				"chacha20-poly1305": "chacha20-ietf-poly1305",
				"xchacha20-poly1305": "xchacha20-ietf-poly1305",
				"plain": "none",
			};
			method = mapping[_method] || _method;
			const _supportedSs = {
				"none":1, "aes-128-gcm":1, "aes-192-gcm":1, "aes-256-gcm":1,
				"chacha20-ietf-poly1305":1, "xchacha20-ietf-poly1305":1,
				"2022-blake3-aes-128-gcm":1, "2022-blake3-aes-256-gcm":1, "2022-blake3-chacha20-poly1305":1,
				"aes-128-ctr":1, "aes-192-ctr":1, "aes-256-ctr":1,
				"aes-128-cfb":1, "aes-192-cfb":1, "aes-256-cfb":1,
				"rc4-md5":1, "chacha20-ietf":1, "xchacha20":1
			};
			if (method && !_supportedSs[method]) {
				s.innerHTML = "<font color='red'>" + (_lsmI18n("deprecated_cipher") || "Deprecated cipher:") + " " + method + "</font>";
				if (window.pwToast) window.pwToast("⚠ " + (_lsmI18n("deprecated_cipher") || "Deprecated cipher:") + " " + method, "warn");
				return false;
			}

			opt.set(dom_prefix + 'address', unbracketIP(server));
			opt.set(dom_prefix + 'port', port);
			opt.set(dom_prefix + 'password', password || "");
			opt.set(dom_prefix + 'method', method || "");
			opt.set(dom_prefix + 'ss_method', method || "");
			opt.set(dom_prefix + 'tcp_fast_open', queryParam.tfo);

			if (plugin && plugin != "none") {
				plugin = (plugin === "simple-obfs") ? "obfs-local" : plugin;
				opt.set(dom_prefix + 'plugin_enabled', true);
				opt.set(dom_prefix + 'plugin', plugin || "none");
				opt.set(dom_prefix + 'plugin_opts', pluginOpts || "");
				//部分订阅 ShadowTLS 采用 SIP003
				if (plugin === "shadow-tls") {
					pluginOpts = pluginOpts.replace(/(^|;)password=/, '$1passwd=');
					pluginOpts = pluginOpts.replace(/(^|;)version=([123])(?=;|$)/, '$1v$2=1');
					if (dom_prefix === "singbox_") {
						const opts = Object.fromEntries(pluginOpts.split(';').map(item => item.split('=', 2)));
						const host = opts.host;
						const password = opts.passwd;
						const versionKey = Object.keys(opts).find(key => /^v[123]$/.test(key));
						const version = versionKey ? versionKey.slice(1) : "1";
						opt.set(dom_prefix + 'shadowtls', true);
						opt.set(dom_prefix + 'shadowtls_version', version);
						opt.set(dom_prefix + 'shadowtls_password', password || "");
						opt.set(dom_prefix + 'shadowtls_serverName', host || "");
						opt.set(dom_prefix + 'plugin_enabled', false);
					}
				}
			} else {
				opt.set(dom_prefix + 'plugin', "none");
			}

			if (param !== undefined) {
				opt.set('remarks', decodeURIComponent(param));
			}

			if (Object.keys(queryParam).length > 0 && !queryParam.plugin) {
				if (queryParam.security) {
					if (queryParam.security == "tls") {
						opt.set(dom_prefix + 'tls', true);
						opt.set(dom_prefix + 'reality', false);
						opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
						opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
						opt.set(
							dom_prefix + 'tls_allowInsecure',
							!((queryParam.allowinsecure ?? '0') === '0' && (queryParam.allowInsecure ?? '0') === '0' && (queryParam.insecure ?? '0') === '0')
						);
						if (queryParam.fp && queryParam.fp.trim() != "") {
							opt.set(dom_prefix + 'utls', true);
							opt.set(dom_prefix + 'fingerprint', queryParam.fp);
						}
						opt.set(dom_prefix + 'ech', !!queryParam.ech);
						opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
						opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || '');
						opt.set(dom_prefix + 'tls_CertByName', queryParam.vcn || '');
					}

					if (queryParam.security == "reality") {
						opt.set(dom_prefix + 'tls', true);
						opt.set(dom_prefix + 'reality', true);
						opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
						opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
						if (queryParam.fp && queryParam.fp.trim() != "") {
							opt.set(dom_prefix + 'utls', true);
							opt.set(dom_prefix + 'fingerprint', queryParam.fp);
						}
						opt.set(dom_prefix + 'reality_publicKey', queryParam.pbk || '');
						opt.set(dom_prefix + 'reality_shortId', queryParam.sid || '');
						opt.set(dom_prefix + 'reality_spiderX', queryParam.spx || '');
						opt.set(dom_prefix + 'use_mldsa65Verify', !!queryParam.pqv);
						opt.set(dom_prefix + 'reality_mldsa65Verify', queryParam.pqv || '');
					}
				}

				queryParam.type = queryParam.type?.toLowerCase();
				if (queryParam.type === "kcp") {
					queryParam.type = "mkcp";
				}
				if (queryParam.type === "h2") {
					queryParam.type = "http";
				}
				if (queryParam.type === "splithttp") queryParam.type = "xhttp";
				if (queryParam.type === "raw") queryParam.type = "tcp";
				opt.set(dom_prefix + 'transport', queryParam.type);
				if (queryParam.type === "raw" || queryParam.type === "tcp") {
					opt.set(dom_prefix + 'tcp_guise', queryParam.headerType || "none");
					if (queryParam.headerType === "http") {
						opt.setRawHttp(dom_prefix, queryParam.host, queryParam.path);
					}
				} else if (queryParam.type === "ws") {
					opt.set(dom_prefix + 'ws_host', queryParam.host || "");
					opt.set(dom_prefix + 'ws_path', queryParam.path || "");
				} else if (queryParam.type === "http") {
					opt.set(dom_prefix + 'http_host', queryParam.host || "");
					opt.set(dom_prefix + 'http_path', queryParam.path || "");
				} else if (queryParam.type === "quic") {
					opt.set(dom_prefix + 'quic_guise', queryParam.headerType || "none");
					opt.set(dom_prefix + 'quic_security', queryParam.quicSecurity);
					opt.set(dom_prefix + 'quic_key', queryParam.key);
				} else if (queryParam.type === "mkcp") {
					opt.set(dom_prefix + 'mkcp_guise', queryParam.headerType || "none");
					opt.set(dom_prefix + 'mkcp_seed', queryParam.seed || "");
				} else if (queryParam.type === "grpc") {
					opt.set(dom_prefix + 'grpc_serviceName', (queryParam.serviceName || queryParam.path) || "");
					opt.set(dom_prefix + 'grpc_mode', queryParam.mode || "gun");
				} else if (queryParam.type === "xhttp") {
					opt.set(dom_prefix + 'xhttp_host', queryParam.host || "");
					opt.set(dom_prefix + 'xhttp_path', queryParam.path || "");
					opt.set(dom_prefix + 'xhttp_mode', queryParam.mode || "auto");
					opt.set(dom_prefix + 'use_xhttp_extra', !!queryParam.extra);
					opt.set(dom_prefix + 'xhttp_extra', queryParam.extra || "");
				}

				opt.set(dom_prefix + 'uot', queryParam.udp);
				opt.set(dom_prefix + 'use_finalmask', !!queryParam.fm);
				opt.set(dom_prefix + 'finalmask', queryParam.fm || "");

				if (queryParam["shadow-tls"]) {
					//解析SS Shadow-TLS 专用参数
					const parseShadowTLSParams = function(base64Str, outObj) {
						try {
							let obj = JSON.parse(b64decsafe(base64Str));
							if (outObj && typeof outObj === "object") {
								for (let k in obj) outObj[k] = obj[k];
							}
							let out = [];
							if (obj.version) out.push("v" + obj.version + "=1");
							if (obj.password) out.push("passwd=" + obj.password);
							for (let k in obj)
								if (k !== "version" && k !== "password")
									out.push(k + "=" + obj[k]);
							return out.join(";");
						} catch (e) {
							return "";
						}
					}
					if (dom_prefix === "singbox_") {
						let shadowtlsOpt = {};
						parseShadowTLSParams(queryParam["shadow-tls"], shadowtlsOpt);
						if (Object.keys(shadowtlsOpt).length > 0) {
							opt.set(dom_prefix + 'shadowtls', true);
							opt.set(dom_prefix + 'shadowtls_version', shadowtlsOpt.version || "1");
							opt.set(dom_prefix + 'shadowtls_password', shadowtlsOpt.password || "");
							opt.set(dom_prefix + 'shadowtls_serverName', shadowtlsOpt.host || "");
							if (shadowtlsOpt.fingerprint) {
								opt.set(dom_prefix + 'shadowtls_utls', true);
								opt.set(dom_prefix + 'shadowtls_fingerprint', shadowtlsOpt.fingerprint || "chrome");
							}
						}
					}
				}
			}
		}
		if (link_type === "trojan") {
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
				opt.set(dom_prefix + 'protocol', "trojan");
			} else {
				return;
			}
			var m = parseNodeUrl(link);
			var password = m.passwd;
			if (password === "") {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
				return false;
			}
			var queryParam = {};
			if (m.search.length > 1) {
				var query = m.search.replace('/?', '?').split('?');
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (var i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx));
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', m.port || "443");
			opt.set(dom_prefix + 'password', decodeURIComponent(password));

			queryParam.type = queryParam.type ? queryParam.type.toLowerCase() : "tcp";
			if (queryParam.type === "kcp") {
				queryParam.type = "mkcp";
			}
			if (queryParam.type === "h2") {
				queryParam.type = "http";
			}
			if (queryParam.type === "splithttp") queryParam.type = "xhttp";
			if (queryParam.type === "raw") queryParam.type = "tcp";
			opt.set(dom_prefix + 'transport', queryParam.type);
			if (queryParam.type === "raw" || queryParam.type === "tcp") {
				opt.set(dom_prefix + 'tcp_guise', queryParam.headerType || "none");
				if (queryParam.headerType === "http") {
					opt.setRawHttp(dom_prefix, queryParam.host, queryParam.path);
				}
			} else if (queryParam.type === "ws") {
				opt.set(dom_prefix + 'ws_host', queryParam.host || "");
				opt.set(dom_prefix + 'ws_path', queryParam.path || "");
			} else if (queryParam.type === "http") {
				opt.set(dom_prefix + 'http_host', queryParam.host || "");
				opt.set(dom_prefix + 'http_path', queryParam.path || "");
			} else if (queryParam.type === "quic") {
				opt.set(dom_prefix + 'quic_guise', queryParam.headerType || "none");
				opt.set(dom_prefix + 'quic_security', queryParam.quicSecurity);
				opt.set(dom_prefix + 'quic_key', queryParam.key);
			} else if (queryParam.type === "mkcp") {
				opt.set(dom_prefix + 'mkcp_guise', queryParam.headerType || "none");
				opt.set(dom_prefix + 'mkcp_seed', queryParam.seed || "");
			} else if (queryParam.type === "grpc") {
				opt.set(dom_prefix + 'grpc_serviceName', (queryParam.serviceName || queryParam.path) || "");
				opt.set(dom_prefix + 'grpc_mode', queryParam.mode || "gun");
			} else if (queryParam.type === "xhttp") {
				opt.set(dom_prefix + 'xhttp_host', queryParam.host || "");
				opt.set(dom_prefix + 'xhttp_path', queryParam.path || "");
				opt.set(dom_prefix + 'xhttp_mode', queryParam.mode || "auto");
				opt.set(dom_prefix + 'use_xhttp_extra', !!queryParam.extra);
				opt.set(dom_prefix + 'xhttp_extra', queryParam.extra || "");
			} else if (queryParam.type === "httpupgrade") {
				opt.set(dom_prefix + 'httpupgrade_host', queryParam.host || "");
				opt.set(dom_prefix + 'httpupgrade_path', queryParam.path || "");
			}

			queryParam.security = queryParam.security || "tls";
			if (queryParam.security == "tls" || queryParam.security == "reality") {
				if (queryParam.security == "tls") {
					opt.set(dom_prefix + 'tls', true);
					opt.set(dom_prefix + 'reality', false);
					opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
					opt.set(dom_prefix + 'tls_serverName', queryParam.peer || queryParam.sni || "");
					if (queryParam.fp && queryParam.fp.trim() != "") {
						opt.set(dom_prefix + 'utls', true);
						opt.set(dom_prefix + 'fingerprint', queryParam.fp);
					}
					opt.set(dom_prefix + 'ech', !!queryParam.ech);
					opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
					opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || '');
					opt.set(dom_prefix + 'tls_CertByName', queryParam.vcn || '');
					opt.set(
						dom_prefix + 'tls_allowInsecure',
						!((queryParam.allowinsecure ?? '0') === '0' && (queryParam.allowInsecure ?? '0') === '0' && (queryParam.insecure ?? '0') === '0')
					);
				}
				if (queryParam.security == "reality") {
					opt.set(dom_prefix + 'tls', true);
					opt.set(dom_prefix + 'reality', true);
					opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
					opt.set(dom_prefix + 'tls_serverName', queryParam.peer || queryParam.sni || "");
					if (queryParam.fp && queryParam.fp.trim() != "") {
						opt.set(dom_prefix + 'utls', true);
						opt.set(dom_prefix + 'fingerprint', queryParam.fp);
					}
					opt.set(dom_prefix + 'reality_publicKey', queryParam.pbk || '');
					opt.set(dom_prefix + 'reality_shortId', queryParam.sid || '');
					opt.set(dom_prefix + 'reality_spiderX', queryParam.spx || '');
					opt.set(dom_prefix + 'use_mldsa65Verify', !!queryParam.pqv);
					opt.set(dom_prefix + 'reality_mldsa65Verify', queryParam.pqv || '');
				}
			}

			opt.set(dom_prefix + 'tcp_fast_open', queryParam.tfo);
			opt.set(dom_prefix + 'use_finalmask', !!queryParam.fm);
			opt.set(dom_prefix + 'finalmask', queryParam.fm || "");

			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}
		if (link_type === "vmess") {
			var rawVmRest = (link.slice(link.indexOf("://") + 3) || "").trim();
			var preQueryVm = rawVmRest.split(/[?#]/)[0] || "";
			var sstr = preQueryVm.indexOf("@") !== -1 ? "" : b64DecodeUnicode(rawVmRest.replace(/#.*/, "").trim());
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			} else {
				return;
			}
			opt.set(dom_prefix + 'protocol', "vmess");

			let ssm = {};
			if (preQueryVm.indexOf("@") !== -1) {
				var vmParsed = parseNodeUrl(link);
				var vmQp = {};
				if (vmParsed.search.length > 1) {
					var vmPairs = vmParsed.search.replace(/^\?/, "").split("&");
					for (var vi = 0; vi < vmPairs.length; vi++) {
						var veq = vmPairs[vi].indexOf("=");
						if (veq > 0) {
							var vk = decodeURIComponent(vmPairs[vi].slice(0, veq));
							var vv = vmPairs[vi].slice(veq + 1);
							if (/^(pbk|ech|pqv|pcs|spki|extra|seed|key|fm)$/i.test(vk)) vv = vv.replace(/\+/g, "%2B");
							vmQp[vk] = decodeURIComponent(vv);
						}
					}
				}
				ssm = {
					ps: vmParsed.hash ? decodeURIComponent(vmParsed.hash.slice(1)) : unbracketIP(vmParsed.hostname),
					add: unbracketIP(vmParsed.hostname),
					port: vmParsed.port || "443",
					id: decodeURIComponent(vmParsed.passwd || ""),
					aid: vmQp.alterId || vmQp.aid || "0",
					scy: vmQp.encryption || "auto",
					net: vmQp.type || "tcp",
					type: vmQp.headerType || "none",
					host: vmQp.host || vmQp.authority || "",
					path: vmQp.serviceName || vmQp.path || "",
					seed: vmQp.seed || "",
					key: vmQp.key || "",
					mode: vmQp.mode || "auto",
					extra: vmQp.extra || "",
					tls: (vmQp.security === "tls" || vmQp.tls === "1" || vmQp.tls === "tls") ? "tls" : "",
					sni: vmQp.sni || vmQp.peer || "",
					alpn: vmQp.alpn || "",
					fp: vmQp.fp || "",
					ech: vmQp.ech || "",
					pcs: vmQp.pcs || "",
					allowInsecure: vmQp.allowInsecure || vmQp.allowinsecure || vmQp.insecure || "0",
					tfo: vmQp.tfo,
					fm: vmQp.fm || "",
				};
			} else if (is_json(sstr)) {
				// vmess://base64(json)
				ssm = JSON.parse(sstr);
			} else if (sstr.indexOf("?") > 0) {
				// vmess://base64(auto:uuid@host:port)?tfo=1&remark=xxx&&alterId=0&obfs=websocket&path=%2F&obfsParam=host (obfs ~= ws obfsParam={})
				sstr = sstr.replace("/?", "?");
				const ploc = sstr.indexOf("?");
				let url0 = sstr.substr(0, ploc);
				let paramStr = sstr.substr(ploc + 1);

				const m = new URL("https://" + b64decsafe(url0));
				if (m.username !== "") {
					ssm.security = m.username;
					ssm.id = m.password || m.username;
				} else {
					ssm.security = "auto";
					ssm.id = m.password || m.username;
				}
				ssm.add = unbracketIP(m.hostname);
				ssm.port = m.port || "443";

				const params = {};
				const pairs = paramStr.split("&");
				for (let i = 0; i < pairs.length; i++) {
					const v = pairs[i];
					const s = v.indexOf("=");
					if (s > 0) {
						params[v.substring(0, s)] = decodeURIComponent(v.substring(s + 1));
					}
				}
				ssm.ps = params.remark || params.remarks;
				ssm.net = (params.obfs === "websocket") ? "ws" : (params.obfs || "tcp");
				ssm.path = params.path;
				ssm.aid = params.alterId || "0";
				ssm.tls = params.tls;
				ssm.sni = params.peer;
				ssm.tfo = params.tfo;
				if (is_json(params.obfsParam)) {
					const op_info = JSON.parse(params.obfsParam);
					if (op_info.header) ssm.type = op_info.header;
					if (op_info.Host) ssm.host = op_info.Host;
				} else {
					ssm.host = params.obfsParam;
				}
				ssm.allowinsecure = params.allowInsecure;
			} else {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
				return false;
			}

			opt.set('remarks', ssm.ps);
			opt.set(dom_prefix + 'address', unbracketIP(ssm.add));
			opt.set(dom_prefix + 'port', ssm.port);
			opt.set(dom_prefix + 'uuid', ssm.id);
			opt.set(dom_prefix + 'security', ssm.security || ssm.scy || "auto");
			opt.set(dom_prefix + 'tls', ssm.tls === "tls" || ssm.tls === "1");
			if (ssm.tls === "tls" || ssm.tls === "1") {
				opt.set(dom_prefix + 'tls_serverName', ssm.sni || ssm.host);
				opt.set(dom_prefix + 'alpn', ssm.alpn || "default");
				if (ssm.fp && ssm.fp !== "") {
					opt.set(dom_prefix + 'utls', true);
					opt.set(dom_prefix + 'fingerprint', ssm.fp);
				}
				opt.set(dom_prefix + 'tls_pinSHA256', ssm.pcs || "");
				opt.set(
					dom_prefix + 'tls_allowInsecure',
					!((ssm.allowinsecure ?? '0') === '0' && (ssm.allowInsecure ?? '0') === '0' && (ssm.insecure ?? '0') === '0')
				);
			}
			ssm.net = (ssm.net || "tcp").toLowerCase();
			if (ssm.net === "kcp" || ssm.net === "mkcp")
				ssm.net = "mkcp"
			if (ssm.net === "splithttp") ssm.net = "xhttp";
			if (ssm.net === "raw") ssm.net = "tcp";
			if (ssm.net === "h2" || ssm.net === "http") {
				ssm.net = "http";
			}
			opt.set(dom_prefix + 'transport', ssm.net);
			if (ssm.net === "raw" || ssm.net === "tcp") {
				const headerType = ssm.type || (ssm.host ? "http" : "none");
				opt.set(dom_prefix + 'tcp_guise', headerType === "http" ? "http" : "none");
				if (headerType === "http") {
					opt.setRawHttp(dom_prefix, ssm.host, ssm.path);
				}
			} else if (ssm.net === "ws") {
				opt.set(dom_prefix + 'ws_host', ssm.host);
				opt.set(dom_prefix + 'ws_path', ssm.path);
			} else if (ssm.net === "http") {
				opt.set(dom_prefix + 'http_host', ssm.host || "");
				opt.set(dom_prefix + 'http_path', ssm.path || "");
			} else if (ssm.net === "quic") {
				opt.set(dom_prefix + 'quic_security', ssm.security || ssm.securty);
				opt.set(dom_prefix + 'quic_key', ssm.key);
			} else if (ssm.net === "kcp" || ssm.net === "mkcp") {
				opt.set(dom_prefix + 'mkcp_guise', ssm.type || "none");
				opt.set(dom_prefix + 'mkcp_seed', ssm.seed || "");
			} else if (ssm.net === "grpc") {
				opt.set(dom_prefix + 'grpc_serviceName', ssm.path);
			} else if (ssm.net === "xhttp") {
				opt.set(dom_prefix + 'xhttp_host', ssm.host || "");
				opt.set(dom_prefix + 'xhttp_path', ssm.path || "");
				opt.set(dom_prefix + 'xhttp_mode', ssm.mode || "auto");
				var _ssm_ex = (typeof ssm.extra === "object" && ssm.extra !== null) ? JSON.stringify(ssm.extra) : (ssm.extra || "");
				opt.set(dom_prefix + 'use_xhttp_extra', !!_ssm_ex);
				opt.set(dom_prefix + 'xhttp_extra', _ssm_ex);
			} else if (ssm.net === "httpupgrade") {
				opt.set(dom_prefix + 'httpupgrade_host', ssm.host || "");
				opt.set(dom_prefix + 'httpupgrade_path', ssm.path || "");
			}
			opt.set(dom_prefix + 'tcp_fast_open', ssm.tfo);
			opt.set(dom_prefix + 'use_finalmask', !!ssm.fm);
			opt.set(dom_prefix + 'finalmask', ssm.fm || "");
		}
		if (link_type === "vless") {
			if (has_singbox) {
				dom_prefix = "singbox_";
			} else {
				return;
			}

			var m = parseNodeUrl(link);
			var password = m.passwd;
			if (password === "") {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
				return false;
			}
			var queryParam = {};
			if (m.search.length > 1) {
				var query = m.search.replace('/?', '?').split('?')
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx));
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}

			queryParam.type = (queryParam.type || "tcp").toLowerCase();
			opt.set('type', "sing-box");

			opt.set(dom_prefix + 'protocol', "vless");
			opt.set(dom_prefix + 'uuid', password);
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', m.port || "443");

			var _vlEnc = (queryParam.encryption && queryParam.encryption.trim() !== "") ? queryParam.encryption.trim() : "none";
			opt.set(dom_prefix + 'encryption', _vlEnc);
			if (queryParam.flow === "xtls-rprx-vision-udp443") queryParam.flow = "xtls-rprx-vision";
			opt.set(dom_prefix + 'flow', queryParam.flow || '');
			if (!queryParam.security && queryParam.flow && _vlEnc === "none") {
				queryParam.security = "tls";
			}
			if (!queryParam.security || queryParam.security === "none") {
				opt.set(dom_prefix + 'tls', false);
				opt.set(dom_prefix + 'reality', false);
			}
			if (queryParam.security) {
				if (queryParam.security == "tls") {
					opt.set(dom_prefix + 'tls', true);
					opt.set(dom_prefix + 'reality', false);
					opt.set(dom_prefix + 'flow', queryParam.flow || '');
					opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
					opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
					opt.set(
						dom_prefix + 'tls_allowInsecure',
						!((queryParam.allowinsecure ?? '0') === '0' && (queryParam.allowInsecure ?? '0') === '0' && (queryParam.insecure ?? '0') === '0')
					);
					if (queryParam.fp && queryParam.fp.trim() != "") {
						opt.set(dom_prefix + 'utls', true);
						opt.set(dom_prefix + 'fingerprint', queryParam.fp);
					}
					opt.set(dom_prefix + 'ech', !!queryParam.ech);
					opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
					opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || '');
					opt.set(dom_prefix + 'tls_CertByName', queryParam.vcn || '');
				}

				if (queryParam.security == "reality") {
					opt.set(dom_prefix + 'tls', true);
					opt.set(dom_prefix + 'reality', true);
					opt.set(dom_prefix + 'flow', queryParam.flow || '');
					opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
					opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
					if (queryParam.fp && queryParam.fp.trim() != "") {
						opt.set(dom_prefix + 'utls', true);
						opt.set(dom_prefix + 'fingerprint', queryParam.fp);
					}
					opt.set(dom_prefix + 'reality_publicKey', queryParam.pbk || '');
					opt.set(dom_prefix + 'reality_shortId', queryParam.sid || '');
					opt.set(dom_prefix + 'reality_spiderX', queryParam.spx || '');
					opt.set(dom_prefix + 'use_mldsa65Verify', !!queryParam.pqv);
					opt.set(dom_prefix + 'reality_mldsa65Verify', queryParam.pqv || '');
				}

			}

			if (queryParam.type === "kcp") {
				queryParam.type = "mkcp";
			}
			if (queryParam.type === "h2") {
				queryParam.type = "http";
			}
			if (queryParam.type === "splithttp") queryParam.type = "xhttp";
			if (queryParam.type === "raw") queryParam.type = "tcp";
			opt.set(dom_prefix + 'transport', queryParam.type);
			if (queryParam.type === "raw" || queryParam.type === "tcp") {
				opt.set(dom_prefix + 'tcp_guise', queryParam.headerType || "none");
				if (queryParam.headerType === "http") {
					opt.setRawHttp(dom_prefix, queryParam.host, queryParam.path);
				}
			} else if (queryParam.type === "ws") {
				opt.set(dom_prefix + 'ws_host', queryParam.host || "");
				opt.set(dom_prefix + 'ws_path', queryParam.path || "");
			} else if (queryParam.type === "h2" || queryParam.type === "http") {
				opt.set(dom_prefix + 'http_host', queryParam.host || "");
				opt.set(dom_prefix + 'http_path', queryParam.path || "");
			} else if (queryParam.type === "quic") {
				opt.set(dom_prefix + 'quic_guise', queryParam.headerType || "none");
				opt.set(dom_prefix + 'quic_security', queryParam.quicSecurity);
				opt.set(dom_prefix + 'quic_key', queryParam.key);
			} else if (queryParam.type === "kcp" || queryParam.type === "mkcp") {
				opt.set(dom_prefix + 'mkcp_guise', queryParam.headerType || "none");
				opt.set(dom_prefix + 'mkcp_seed', queryParam.seed || "");
			} else if (queryParam.type === "grpc") {
				opt.set(dom_prefix + 'grpc_serviceName', (queryParam.serviceName || queryParam.path) || "");
				opt.set(dom_prefix + 'grpc_mode', queryParam.mode || "gun");
			} else if (queryParam.type === "xhttp") {
				opt.set(dom_prefix + 'xhttp_host', queryParam.host || "");
				opt.set(dom_prefix + 'xhttp_path', queryParam.path || "");
				opt.set(dom_prefix + 'xhttp_mode', queryParam.mode || "auto");
				opt.set(dom_prefix + 'use_xhttp_extra', !!queryParam.extra);
				opt.set(dom_prefix + 'xhttp_extra', queryParam.extra || "");
			} else if (queryParam.type === "httpupgrade") {
				opt.set(dom_prefix + 'httpupgrade_host', queryParam.host || "");
				opt.set(dom_prefix + 'httpupgrade_path', queryParam.path || "");
			}

			opt.set(dom_prefix + 'tcp_fast_open', queryParam.tfo);
			opt.set(dom_prefix + 'use_finalmask', !!queryParam.fm);
			opt.set(dom_prefix + 'finalmask', queryParam.fm || "");

			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}
		if (link_type === "hysteria2" || link_type === "hy2") {
			var m = parseNodeUrl(link);
			var password = m.passwd;
			if (password === "") {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
				return false;
			}
			var queryParam = {};
			if (m.search.length > 1) {
				var query = m.search.replace('/?', '?').split('?')
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx));
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}
			dom_prefix = "singbox_";
			opt.set('type', "sing-box");
			opt.set(dom_prefix + 'protocol', "hysteria2");
			opt.set(dom_prefix + 'hysteria2_auth_password', decodeURIComponent(password));
			if (queryParam["obfs-password"] || queryParam["obfs_password"]) {
				opt.set(dom_prefix + 'hysteria2_obfs_type', queryParam.obfs || "salamander");
				opt.set(dom_prefix + 'hysteria2_obfs_password', queryParam["obfs-password"] || queryParam["obfs_password"]);
			}
			if (queryParam.obfs === "gecko") {
				opt.set(dom_prefix + 'hysteria2_obfs_MinPacketSize', queryParam.minPacketSize || "512");
				opt.set(dom_prefix + 'hysteria2_obfs_MaxPacketSize', queryParam.maxPacketSize || "1200");
			}
			opt.set(dom_prefix + 'hysteria2_hop', queryParam.mport || "");
			opt.set(dom_prefix + 'use_finalmask', !!queryParam.fm);
			opt.set(dom_prefix + 'finalmask', queryParam.fm || "");
			if (queryParam.pcs || queryParam.pinSHA256) queryParam.allowinsecure = '0';
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', m.port || "443");
			opt.set(dom_prefix + 'tls_serverName', queryParam.sni || "");
			opt.set(
				dom_prefix + 'tls_allowInsecure',
				(queryParam.allowinsecure ?? queryParam.allowInsecure ?? queryParam.insecure ?? '0') === '1'
			);
			opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || queryParam.pinSHA256 || '');
			opt.set(dom_prefix + 'tls_CertByName', queryParam.vcn || '');
			opt.set(dom_prefix + 'ech', !!queryParam.ech);
			opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}
		if (link_type === "tuic") {
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			}
			opt.set(dom_prefix + 'protocol', "tuic");
			var _parsedUrl = new URL("https://" + link_split[1]);
			var username = _parsedUrl.username;
			var password = _parsedUrl.password;
			var hostname = _parsedUrl.hostname;
			var port = _parsedUrl.port;
			var search = _parsedUrl.search;
			var hash = _parsedUrl.hash;
			if (!username || !password) {  //修正某些链接会把uuid和password之间的:进行编码
				const decoded = decodeURIComponent(username || password || "");
				const i = decoded.indexOf(":");
				if (i > -1) {
					username = decoded.slice(0, i);
					password = decoded.slice(i + 1);
				}
			}
			opt.set(dom_prefix + 'uuid', decodeURIComponent(username));
			opt.set(dom_prefix + 'password', decodeURIComponent(password));
			opt.set(dom_prefix + 'address', unbracketIP(hostname));
			opt.set(dom_prefix + 'port', port || "443");
			var queryParam = {};
			if (search.length > 1) {
				var query = search.split('?')
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx)).toLowerCase();
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}
			opt.set(dom_prefix + 'tuic_congestion_control', queryParam.congestion_control || 'cubic');
			opt.set(dom_prefix + 'tuic_udp_relay_mode', queryParam.udp_relay_mode || 'native');
			opt.set(dom_prefix + 'tuic_alpn', queryParam.alpn || 'h3');
			opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
			opt.set(dom_prefix + 'tls_disable_sni', queryParam.disable_sni === "1");
			opt.set(
				dom_prefix + 'tls_allowInsecure',
				!((queryParam.allowinsecure ?? '0') === '0' && (queryParam.insecure ?? '0') === '0' && (queryParam.allow_insecure ?? '0') === '0')
			);
			opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || queryParam.pinSHA256 || '');
			if (hash) {
				opt.set('remarks', decodeURIComponent(hash.substr(1)));
			}
		}
		if (link_type === "anytls") {
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			}
			opt.set(dom_prefix + 'protocol', "anytls");
			var m = parseNodeUrl(link);
			var password = m.passwd;
			if (password === "") {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
				return false;
			}
			opt.set(dom_prefix + 'password', password);
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', m.port || "443");
			var queryParam = {};
			if (m.search.length > 1) {
				var query = m.search.replace('/?', '?').split('?')
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx)).toLowerCase();
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}
			queryParam.security = queryParam.security || "tls";
			if (queryParam.security) {
				opt.set(dom_prefix + 'tls', true);
				if (queryParam.security == "tls") {
					opt.set(dom_prefix + 'reality', false);
				}
				if (queryParam.security == "reality") {
					opt.set(dom_prefix + 'reality', true);
					opt.set(dom_prefix + 'reality_publicKey', queryParam.pbk || '');
					opt.set(dom_prefix + 'reality_shortId', queryParam.sid || '');
				}
				opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
				opt.set(dom_prefix + 'tls_serverName', queryParam.sni || queryParam.peer || '');
				if (queryParam.fp && queryParam.fp.trim() != "") {
					opt.set(dom_prefix + 'utls', true);
					opt.set(dom_prefix + 'fingerprint', queryParam.fp);
				}
				opt.set(dom_prefix + 'tls_allowInsecure', !((queryParam.allowinsecure ?? '0') === '0' && (queryParam.insecure ?? '0') === '0'));
				opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || queryParam.pinSHA256 || '');
			}
			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}
		if (link_type === "naive+https" || link_type === "naive+quic") {
			dom_prefix = "singbox_";
			opt.set('type', "sing-box");
			opt.set(dom_prefix + 'protocol', "naive");
			var _parsedUrl = new URL("https://" + link_split[1]);
			var username = _parsedUrl.username;
			var password = _parsedUrl.password;
			var hostname = _parsedUrl.hostname;
			var port = _parsedUrl.port;
			var search = _parsedUrl.search;
			var hash = _parsedUrl.hash;
			// URL 已按明文冒号拆分；没有分隔符时整个 userinfo 是密码。
			if (link_split[1].split("@", 1)[0].indexOf(":") === -1) {
				password = username;
				username = "";
			}
			opt.set(dom_prefix + 'username', decodeURIComponent(username));
			opt.set(dom_prefix + 'password', decodeURIComponent(password));
			opt.set(dom_prefix + 'address', unbracketIP(hostname));
			opt.set(dom_prefix + 'port', port || "443");
			var queryParam = {};
			if (search.length > 1) {
				var query = search.split('?')
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx));
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}
			opt.set(dom_prefix + 'naive_insecure_concurrency', queryParam['insecure-concurrency'] || '0');
			opt.set(dom_prefix + 'uot', (queryParam.uot ?? '0') === '1');
			opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
			opt.set(dom_prefix + 'ech', !!queryParam.ech);
			opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
			if (link_type === "naive+quic") {
				opt.set(dom_prefix + 'naive_quic', true);
				opt.set(dom_prefix + 'naive_congestion_control', queryParam.congestion_control || 'bbr');
			}
			if (hash) {
				opt.set('remarks', decodeURIComponent(hash.substr(1)));
			}
		}
		if (link_type === "snell") {
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			}
			opt.set(dom_prefix + 'protocol', "snell");
			var m = parseNodeUrl(link);
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', m.port || "443");
			var queryParam = {};
			if (m.search.length > 1) {
				var query = m.search.replace('/?', '?').split('?')
				var queryParams = query[1];
				var queryArray = queryParams.split('&');
				var params;
				for (i = 0; i < queryArray.length; i++) {
					var _eqIdx = queryArray[i].indexOf('=');
					if (_eqIdx > 0) {
						var _qk = decodeURIComponent(queryArray[i].slice(0, _eqIdx)).toLowerCase();
						var _qvRaw = queryArray[i].slice(_eqIdx + 1);
						if (/^(pbk|ech|pqv|pcs|spki|pinsha256|encryption|extra|seed|key|fm)$/i.test(_qk)) _qvRaw = _qvRaw.replace(/\+/g, '%2B');
						queryParam[_qk] = decodeURIComponent(_qvRaw);
					}
				}
			}
			opt.set(dom_prefix + 'password', queryParam.userkey || '');
			opt.set(dom_prefix + 'snell_psk', queryParam.psk || m.passwd || '');
			opt.set(dom_prefix + 'snell_version', queryParam.version || '4');
			opt.set(dom_prefix + 'snell_reuse', queryParam.reuse === '1');
			opt.set(dom_prefix + 'snell_obfs_mode', queryParam.obfs || 'none');
			opt.set(dom_prefix + 'snell_obfs_host', queryParam['obfs-host'] || queryParam.obfs_host || '');
			opt.set(dom_prefix + 'snell_mode', queryParam.mode || 'default');
			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}

		if (link_type === "wireguard") {
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			} else {
				return;
			}
			opt.set(dom_prefix + 'protocol', "wireguard");
			var info = link_split[1].split('@');
			if (!info[1]) {
				s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
				return false;
			}
			var m = parseNodeUrl("wireguard://" + info[1]);
			var host_port = info[1].split(/[/?#]/)[0];
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', host_port.match(/:(\d+)$/)?.[1] || '51820');
			opt.set(dom_prefix + 'wireguard_secret_key', decodeURIComponent(info[0]));
			var queryParam = {};
			if (m.search.length > 1) {
				var queryArray = m.search.substr(1).split('&');
				for (var i = 0; i < queryArray.length; i++) {
					var index = queryArray[i].indexOf('=');
					if (index > 0) {
						queryParam[decodeURIComponent(queryArray[i].substr(0, index)).toLowerCase()] = decodeURIComponent(queryArray[i].substr(index + 1));
					}
				}
			}
			opt.set(dom_prefix + 'wireguard_public_key', queryParam.publickey);
			opt.set(dom_prefix + 'wireguard_preSharedKey', queryParam.presharedkey || '');
			var addresses = ((queryParam.address || queryParam.ip || '') + ',' + (queryParam.ipv6 || '')).split(/[,\s]+/).filter(Boolean);
			var fullName = opt.base + '.' + dom_prefix + 'wireguard_local_address';
			var lists = document.querySelectorAll('.cbi-dynlist');
			for (var i = 0; i < lists.length; i++) {
				var label = lists[i].closest('.cbi-value')?.querySelector('label.cbi-value-title');
				if (label?.getAttribute('for') === fullName) {
					L.dom.callClassMethod(lists[i], 'setValue', addresses);
					lists[i].dispatchEvent(new Event('change', { bubbles: true }));
					break;
				}
			}
			opt.set(dom_prefix + 'wireguard_reserved', queryParam.reserved || '');
			opt.set(dom_prefix + 'wireguard_mtu', queryParam.mtu || '1420');
			opt.set(dom_prefix + 'wireguard_keepAlive', queryParam['persistent-keepalive'] || queryParam.keepalive || '0');

			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}

		if (link_type === "socks" || link_type === "socks5" || link_type === "socks5h" || link_type === "http" || link_type === "https") {
			if (has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			} else {
				return;
			}
			var protocol = (link_type === "http" || link_type === "https") ? "http" : "socks";
			opt.set(dom_prefix + 'protocol', protocol);
			var content = link_split[1];
			var index = content.search(/[?#]/);
			var suffix = index >= 0 ? content.substr(index) : '';
			content = index >= 0 ? content.substr(0, index) : content;
			var base64_auth = false;
			if (protocol === "socks" && content.indexOf('@') === -1 && content.indexOf(':') === -1) {
				content = b64decutf8safe(decodeURIComponent(content));
				base64_auth = true;
			}
			var auth = '';
			var index = content.lastIndexOf('@');
			if (index >= 0) {
				auth = content.substr(0, index);
				content = content.substr(index + 1);
			}
			if (protocol === "socks" && auth.indexOf(':') === -1) {
				auth = b64decutf8safe(decodeURIComponent(auth));
				base64_auth = true;
			}
			var index = auth.indexOf(':');
			var username = index >= 0 ? auth.substr(0, index) : auth;
			var password = index >= 0 ? auth.substr(index + 1) : '';
			if (!base64_auth) {
				username = decodeURIComponent(username);
				password = decodeURIComponent(password);
			}
			var m = new URL(link_type + "://" + content + suffix);
			opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
			opt.set(dom_prefix + 'port', m.port || (protocol === "socks" ? "1080" : (link_type === "https" ? "443" : "80")));
			opt.set(dom_prefix + 'username', username);
			opt.set(dom_prefix + 'password', password);
			opt.set(dom_prefix + 'transport', "tcp");
			var queryParam = {};
			if (m.search.length > 1) {
				var queryArray = m.search.substr(1).split('&');
				for (var i = 0; i < queryArray.length; i++) {
					var index = queryArray[i].indexOf('=');
					if (index > 0) {
						queryParam[decodeURIComponent(queryArray[i].substr(0, index)).toLowerCase()] = decodeURIComponent(queryArray[i].substr(index + 1));
					}
				}
			}
			opt.set(dom_prefix + 'uot', queryParam.uot === '1');
			opt.set(dom_prefix + 'tcp_fast_open', queryParam.tfo === '1');
			opt.set(dom_prefix + 'tls', link_type === "https");
			opt.set(dom_prefix + 'reality', false);
			opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
			opt.set(dom_prefix + 'alpn', queryParam.alpn || 'default');
			opt.set(dom_prefix + 'tls_allowInsecure', (queryParam.allowinsecure || queryParam.insecure || queryParam.allow_insecure || '0') === '1');
			opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || '');
			opt.set(dom_prefix + 'tls_CertByName', queryParam.vcn || '');
			opt.set(dom_prefix + 'utls', !!queryParam.fp);
			opt.set(dom_prefix + 'fingerprint', queryParam.fp || 'chrome');
			opt.set(dom_prefix + 'ech', !!queryParam.ech);
			opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}

		if (link_type === "masque") {
			var content = link_split[1];
			var index = content.indexOf('@');
			var auth = index >= 0 ? content.substr(0, index) : '';
			var m = parseNodeUrl("masque://" + (index >= 0 ? content.substr(index + 1) : content));
			var queryParam = {};
			if (m.search.length > 1) {
				var queryArray = m.search.substr(1).split('&');
				for (var i = 0; i < queryArray.length; i++) {
					var index = queryArray[i].indexOf('=');
					if (index > 0) {
						queryParam[decodeURIComponent(queryArray[i].substr(0, index)).toLowerCase()] = decodeURIComponent(queryArray[i].substr(index + 1));
					}
				}
			}
			var hasExtMasque = !!opt.get("singbox_masque_network");
			var public_key = queryParam.publickey || queryParam['public-key'] || queryParam.public_key || '';
			var warp = !!public_key || !!queryParam.license || m.hostname === 'auto';
			if ((hasExtMasque || !warp) && has_singbox) {
				dom_prefix = "singbox_";
				opt.set('type', "sing-box");
			} else {
				return;
			}
			opt.set(dom_prefix + 'protocol', "masque");
			var mHost = unbracketIP(m.hostname);
			opt.set(dom_prefix + 'address', mHost === 'auto' ? '' : mHost);
			opt.set(dom_prefix + 'port', mHost === 'auto' ? '' : (m.port || '443'));
			var index = auth.indexOf(':');
			if (hasExtMasque) {
				opt.set(dom_prefix + 'masque_network', queryParam.network || queryParam.alpn || 'h3');
				opt.set(dom_prefix + 'masque_private_key', (auth && index < 0) ? decodeURIComponent(auth) : '');
				opt.set(dom_prefix + 'masque_license', queryParam.license || '');
			} else {
				opt.set(dom_prefix + 'username', !warp ? decodeURIComponent(index >= 0 ? auth.substr(0, index) : auth) : '');
				opt.set(dom_prefix + 'password', !warp && index >= 0 ? decodeURIComponent(auth.substr(index + 1)) : '');
			}
			opt.set(dom_prefix + 'masque_path', queryParam.path || '');

			opt.set(dom_prefix + 'tls_serverName', queryParam.sni || '');
			opt.set(dom_prefix + 'tls_pinSHA256', queryParam.pcs || '');
			opt.set(dom_prefix + 'ech', !!queryParam.ech);
			opt.set(dom_prefix + 'ech_config', queryParam.ech || '');
			var headers = JSON.parse(queryParam.headers || '{}');
			var lines = [], user_agent = '';
			for (var key of Object.keys(headers)) {
				if (key.toLowerCase() === 'user-agent') user_agent = headers[key];
				else lines.push(key + ': ' + headers[key]);
			}
			opt.set(dom_prefix + 'user_agent', user_agent);
			opt.set(dom_prefix + 'masque_headers', lines.join('\n'));
			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}

		if ((link_type === "warp" || link_type === "mieru" || link_type === "mierus") && has_singbox) {
			var content = link_split[1];
			var atIdx = content.indexOf('@');
			var auth = atIdx >= 0 ? content.substr(0, atIdx) : '';
			var m = parseNodeUrl("http://" + (atIdx >= 0 ? content.substr(atIdx + 1) : content));
			var queryParam = {};
			if (m.search.length > 1) {
				var queryArray = m.search.substr(1).split('&');
				for (var i = 0; i < queryArray.length; i++) {
					var eq = queryArray[i].indexOf('=');
					if (eq > 0) {
						queryParam[decodeURIComponent(queryArray[i].substr(0, eq)).toLowerCase()] = decodeURIComponent(queryArray[i].substr(eq + 1));
					}
				}
			}
			dom_prefix = "singbox_";
			opt.set('type', "sing-box");
			if (link_type === "warp") {
				opt.set(dom_prefix + 'protocol', "warp");
				var wHost = unbracketIP(m.hostname);
				opt.set(dom_prefix + 'address', (wHost && wHost !== 'auto') ? wHost : '');
				opt.set(dom_prefix + 'port', (wHost && wHost !== 'auto') ? (m.port || '2408') : '');
				opt.set(dom_prefix + 'warp_private_key', auth ? decodeURIComponent(auth) : '');
				opt.set(dom_prefix + 'warp_license', queryParam.license || '');
				opt.set(dom_prefix + 'wireguard_keepAlive', queryParam.keepalive || '0');
				var wAwg = (queryParam.awg === '1' || !!queryParam.jc || !!queryParam.i1);
				opt.set(dom_prefix + 'warp_amnezia', wAwg);
				if (wAwg) {
					['jc','jmin','jmax','i1'].forEach(function(k) {
						if (queryParam[k]) opt.set(dom_prefix + 'amnezia_' + k, queryParam[k]);
					});
				}
			} else {
				opt.set(dom_prefix + 'protocol', "mieru");
				opt.set(dom_prefix + 'address', unbracketIP(m.hostname));
				opt.set(dom_prefix + 'port', m.port || '443');
				var cIdx = auth.indexOf(':');
				opt.set(dom_prefix + 'username', decodeURIComponent(cIdx >= 0 ? auth.substr(0, cIdx) : auth));
				opt.set(dom_prefix + 'password', cIdx >= 0 ? decodeURIComponent(auth.substr(cIdx + 1)) : '');
				opt.set(dom_prefix + 'mieru_transport', String(queryParam.transport || 'TCP').toUpperCase() === 'UDP' ? 'UDP' : 'TCP');
				opt.set(dom_prefix + 'mieru_port_range', queryParam['port-range'] || queryParam.port_range || '');
				if (queryParam.multiplexing) opt.set(dom_prefix + 'mieru_multiplexing', queryParam.multiplexing);
				if (queryParam['handshake-mode']) opt.set(dom_prefix + 'mieru_handshake_mode', queryParam['handshake-mode']);
			}
			if (m.hash) {
				opt.set('remarks', decodeURIComponent(m.hash.substr(1)));
			}
		}

		if (switch_type) {
			sessionStorage.setItem("kwl_fromUrl", JSON.stringify({
				timestamp: Date.now(),
				savetime: 60 * 1000,
				link: link
			}));
			opt.set("type", switch_type);
			return
		}
		if (!dom_prefix) {
			s.innerHTML = "<span class='pw-text-danger'>" + _lsmI18n("invalid_fmt") + "</span>";
			sessionStorage.removeItem("kwl_fromUrl");
			return false;
		}
		if (opt.get(dom_prefix + 'port')) {
			opt.get(dom_prefix + 'port').focus();
			opt.get(dom_prefix + 'port').blur();
		}
		s.innerHTML = "<span class='pw-text-ok'>" + _lsmI18n("import_ok") + "</span>";
		sessionStorage.removeItem("kwl_fromUrl");
		return true;
	}

	function exportConfigFile(btn, sid) {
		window.open((_lsmCfg().gen_url || "") + "?id=" + encodeURIComponent(sid), "_blank")
	}

window.genQrcode = genQrcode;
window.buildUrl = buildUrl;
window.exportUrl = exportUrl;
window.tofromUrl = tofromUrl;
window.fromUrl = fromUrl;
window.exportConfigFile = exportConfigFile;
