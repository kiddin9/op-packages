/* KWall Static View Bundle: include_crypto_gen_helper_0 (browser-cached, named context) */
var __KWL_C_include_crypto_gen_helper_0 = (window.kwlPopCtx ? window.kwlPopCtx('include_crypto_gen_helper_0') : ((window.__KWL_Q && window.__KWL_Q.include_crypto_gen_helper_0 && window.__KWL_Q.include_crypto_gen_helper_0.shift()) || { V: {}, R: {} }));
var _kwlT = window._kwlT || function(k) { return (window._KWL_I18N && window._KWL_I18N[k] != null) ? window._KWL_I18N[k] : k; };
(function() {
	if (window._pwCryptoGenMounted) return;
	window._pwCryptoGenMounted = true;
	var T = (__KWL_C_include_crypto_gen_helper_0.R.cg_i18n);

	function esc(s) {
		return String(s == null ? "" : s).replace(/[&<>"']/g, function(c) {
			return ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", "\"": "&quot;", "'": "&#39;" })[c];
		});
	}

	function copyText(txt, btn) {
		var orig = btn.textContent;
		var done = function() {
			btn.textContent = "✓ " + T.copied;
			setTimeout(function() { btn.textContent = orig; }, 1400);
		};
		if (navigator.clipboard && navigator.clipboard.writeText) {
			navigator.clipboard.writeText(txt).then(done).catch(function() { fallbackCopy(txt, done); });
		} else {
			fallbackCopy(txt, done);
		}
	}

	function fallbackCopy(txt, cb) {
		var ta = document.createElement("textarea");
		ta.value = txt;
		ta.style.position = "fixed";
		ta.style.opacity = "0";
		document.body.appendChild(ta);
		ta.select();
		try { document.execCommand("copy"); if (cb) cb(); } catch (e) {}
		document.body.removeChild(ta);
	}

	function setFieldValue(el, val) {
		if (!el) return;
		el.value = val;
		if (el.type === "password") {
			// Briefly reveal or trigger password widget update cleanly
		}
		el.dispatchEvent(new Event("input", { bubbles: true }));
		el.dispatchEvent(new Event("change", { bubbles: true }));
	}

	function findFieldBySuffix(sfx) {
		return document.querySelector('input[name$=".' + sfx + '"], textarea[name$=".' + sfx + '"], select[name$=".' + sfx + '"]');
	}

	function readCurrentSsMethod() {
		var sel = findFieldBySuffix("singbox_ss_method") || findFieldBySuffix("ss_method") || findFieldBySuffix("method");
		if (sel && sel.value) return sel.value;
		return "";
	}

	function readEchDomain() {
		var d = findFieldBySuffix("singbox_tls_serverName") || findFieldBySuffix("tls_serverName");
		return (d && d.value) ? d.value.trim() : "";
	}

	function showPairedBox(fieldWrap, title, val, isMultiline) {
		if (!fieldWrap) return;
		var box = fieldWrap.querySelector(".pw-cgen-paired");
		if (!box) {
			box = document.createElement("div");
			box.className = "pw-cgen-paired";
			fieldWrap.appendChild(box);
		}
		box.innerHTML = '<div style="min-width:0;flex:1 1 240px;">'
			+ '<div style="font-weight:700;color:#059669;">🔑 ' + esc(title) + '</div>'
			+ (isMultiline ? ('<pre>' + esc(val) + '</pre>') : ('<code>' + esc(val) + '</code>'))
			+ '</div>'
			+ '<button type="button" class="pw-cgen-btn pw-cgen-copy">📋 ' + esc(T.copy) + '</button>';
		var cbtn = box.querySelector(".pw-cgen-copy");
		if (cbtn) {
			cbtn.addEventListener("click", function() { copyText(val, cbtn); });
		}
	}

	function requestGen(btn, kind, param, onResult) {
		btn.disabled = true;
		var fd = new FormData();
		fd.append("kind", kind);
		if (param) fd.append("param", param);
		fetch(T.url, { method: "POST", body: fd })
			.then(function(r) { return r.json(); })
			.then(function(res) {
				btn.disabled = false;
				if (!res || !res.ok) {
					var msg = (res && res.message) || T.failed;
					if (window.pwToast) window.pwToast(msg, "err"); else alert(msg);
					return;
				}
				onResult(res);
			})
			.catch(function() {
				btn.disabled = false;
				if (window.pwToast) window.pwToast(T.failed, "err"); else alert(T.failed);
			});
	}

	function attachGenerator(el, spec) {
		if (!el || el.dataset.pwCgenBound) return;
		el.dataset.pwCgenBound = "1";
		var fieldWrap = el.closest(".cbi-value-field") || el.parentNode;
		if (!fieldWrap) return;

		var bar = document.createElement("span");
		bar.className = "pw-cgen-bar" + (el.tagName === "TEXTAREA" ? " is-block" : "");

		(spec.buttons || [{ label: spec.label || T.gen, kind: spec.kind, getParam: spec.getParam }]).forEach(function(bdef) {
			var btn = document.createElement("button");
			btn.type = "button";
			btn.className = "pw-cgen-btn";
			btn.textContent = "⚡ " + bdef.label;
			btn.addEventListener("click", function() {
				var p = bdef.getParam ? bdef.getParam() : (bdef.param || "");
				requestGen(btn, bdef.kind, p, function(res) {
					setFieldValue(el, res.value || "");
					if (spec.onPaired) spec.onPaired(res, fieldWrap);
				});
			});
			bar.appendChild(btn);
		});

		if (el.tagName === "TEXTAREA") {
			fieldWrap.appendChild(bar);
		} else {
			// Insert after LuCI password reveal icon if present, otherwise after input
			var anchor = el.nextElementSibling;
			if (anchor && (anchor.classList.contains("cbi-input-password") || anchor.tagName === "IMG" || anchor.className.indexOf("icon") !== -1)) {
				anchor.insertAdjacentElement("afterend", bar);
			} else {
				el.insertAdjacentElement("afterend", bar);
			}
		}
	}

	function mountAll() {
		// 1. UUID (Client Node, Server User)
		["singbox_uuid", "uuid"].forEach(function(sfx) {
			var el = findFieldBySuffix(sfx);
			if (el) attachGenerator(el, { kind: "uuid", label: T.gen });
		});

		// 2. Shadowsocks / SS-2022 Password (cipher-aware on node/server; dual 16B/32B buttons on user_config)
		["singbox_password", "singbox_ss_password"].forEach(function(sfx) {
			var el = findFieldBySuffix(sfx);
			if (el) {
				attachGenerator(el, {
					kind: "ss_key",
					label: T.gen,
					getParam: readCurrentSsMethod
				});
			}
		});
		var userPwd = findFieldBySuffix("password");
		if (userPwd && !findFieldBySuffix("singbox_password")) {
			attachGenerator(userPwd, {
				buttons: [
					{ label: T.gen_16b, kind: "ss_key", param: "2022-blake3-aes-128-gcm" },
					{ label: T.gen_32b, kind: "ss_key", param: "2022-blake3-aes-256-gcm" }
				]
			});
		}

		// 3. REALITY Short ID (Client & Server)
		var rSid = findFieldBySuffix("singbox_reality_shortId");
		if (rSid) attachGenerator(rSid, { kind: "reality_short_id", label: T.gen });

		// 4. Server REALITY Private Key -> paired Client Public Key copy banner
		var rPriv = findFieldBySuffix("singbox_reality_private_key");
		if (rPriv) {
			attachGenerator(rPriv, {
				kind: "reality_keypair",
				label: T.gen_pair,
				onPaired: function(res, wrap) {
					if (res.public_key) showPairedBox(wrap, T.paired_reality_pub, res.public_key, false);
				}
			});
		}

		// 5. Server ECH Key -> paired Client ECH Config copy banner
		var echKey = findFieldBySuffix("singbox_ech_key");
		if (echKey) {
			attachGenerator(echKey, {
				kind: "ech_keypair",
				label: T.gen_pair,
				getParam: readEchDomain,
				onPaired: function(res, wrap) {
					if (res.ech_config) showPairedBox(wrap, T.paired_ech_cfg, res.ech_config, true);
				}
			});
		}

		// 6. Client WireGuard Secret Key -> show paired local Public Key without overwriting remote Peer Public Key!
		var cWgPriv = findFieldBySuffix("singbox_wireguard_secret_key");
		if (cWgPriv) {
			attachGenerator(cWgPriv, {
				kind: "wg_keypair",
				label: T.gen_pair,
				onPaired: function(res, wrap) {
					if (res.public_key) showPairedBox(wrap, T.paired_wg_pub, res.public_key, false);
				}
			});
		}

		// 7. Server / User WireGuard Private Key -> auto-fill paired Public Key + copy banner
		["singbox_wireguard_private_key", "wireguard_private_key"].forEach(function(sfx) {
			var sWgPriv = findFieldBySuffix(sfx);
			if (sWgPriv) {
				attachGenerator(sWgPriv, {
					kind: "wg_keypair",
					label: T.gen_pair,
					onPaired: function(res, wrap) {
						var pubSfx = (sfx === "wireguard_private_key") ? "wireguard_public_key" : "singbox_wireguard_public_key";
						var sPub = findFieldBySuffix(pubSfx);
						if (sPub && res.public_key) setFieldValue(sPub, res.public_key);
						if (res.public_key) showPairedBox(wrap, T.paired_wg_pub, res.public_key, false);
					}
				});
			}
		});

		// 8. WireGuard Pre-Shared Key
		["singbox_wireguard_preSharedKey", "wireguard_pre_shared_key"].forEach(function(sfx) {
			var el = findFieldBySuffix(sfx);
			if (el) attachGenerator(el, { kind: "wg_psk", label: T.gen });
		});
	}

	if (document.readyState === "loading") {
		document.addEventListener("DOMContentLoaded", function() { mountAll(); setTimeout(mountAll, 300); });
	} else {
		mountAll();
		setTimeout(mountAll, 300);
	}
})();
