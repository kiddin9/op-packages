'use strict';
'require baseclass';

function loadStyle(href) {
	if (!document.querySelector('link[href="' + href + '"]')) {
		var link = document.createElement('link');
		link.rel = 'stylesheet';
		link.href = href;
		document.head.appendChild(link);
	}
}

function loadScript(src) {
	return new Promise(function(resolve, reject) {
		var existing = document.querySelector('script[src="' + src + '"]');
		if (existing) {
			resolve();
			return;
		}
		var s = document.createElement('script');
		s.src = src;
		s.async = false;
		s.onload = function() { resolve(); };
		s.onerror = function() {
			if (s.parentNode) s.parentNode.removeChild(s);
			reject(new Error('Failed to load ' + src));
		};
		document.head.appendChild(s);
	});
}

function ensureEditorStyles() {
	if (document.getElementById('daeu-editor-custom-style')) return;

	var style = document.createElement('style');
	style.id = 'daeu-editor-custom-style';
	style.textContent = [
		'.cbi-value.hidden { display: none !important; }',
		'.daeu-status-field { display: inline-flex !important; align-items: center !important; justify-content: flex-start !important; gap: 16px !important; flex-wrap: wrap !important; min-height: 32px !important; }',
		'.daeu-editor-toolbar { margin-bottom: 6px !important; margin-top: 0 !important; display: flex !important; align-items: center !important; justify-content: flex-start !important; }',
		'.cm-format-btn { margin: 0 !important; cursor: pointer !important; }',
		'.daeu-code-row { display: block !important; }',
		'.daeu-code-row > .cbi-value-title { display: block !important; width: auto !important; flex: none !important; padding: 0 0 6px 0 !important; }',
		'.daeu-code-row > .cbi-value-field { display: block !important; width: auto !important; flex: none !important; }',
		'.daeu-editor { display: block !important; width: 100% !important; min-width: 0 !important; }',
		'.daeu-editor > .CodeMirror { width: 100% !important; }',
		'.daeu-editor-compact > .CodeMirror { min-height: 240px !important; }',
		'.CodeMirror {',
		'	border: 1px solid var(--border, #d5d9de) !important;',
		'	border: 1px solid var(--border, light-dark(#d5d9de, #2a2f37)) !important;',
		'	border-radius: var(--radius-base, 4px);',
		'	height: auto;',
		'	min-height: 480px;',
		'	font-family: var(--font-mono, monospace);',
		'	font-size: 13px;',
		'	background: var(--background, var(--background-color-high, #ffffff)) !important;',
		'	background: var(--background, var(--background-color-high, light-dark(#ffffff, #16181c))) !important;',
		'	color: var(--foreground, var(--text, var(--text-color-highest, #1f2328))) !important;',
		'	color: var(--foreground, var(--text, var(--text-color-highest, light-dark(#1f2328, #e6e8ea)))) !important;',
		'	box-shadow: none;',
		'}',
		'.CodeMirror-gutters {',
		'	border-right: 1px solid var(--border, light-dark(#e3e6ea, #262b33)) !important;',
		'	background: var(--surface-raised, var(--surface-sunken, var(--background-color-low, #f7f7f7))) !important;',
		'	background: var(--surface-raised, var(--surface-sunken, var(--background-color-low, light-dark(#f7f7f7, #111317)))) !important;',
		'}',
		'.CodeMirror-linenumber { color: var(--muted-foreground, var(--text-muted, #8a919b)) !important; }',
		'.CodeMirror-linenumber { color: var(--muted-foreground, var(--text-muted, light-dark(#8a919b, #6b7686))) !important; }',
		'.CodeMirror-cursor { border-left: 1px solid var(--foreground, var(--text, light-dark(#1f2328, #e6e8ea))) !important; }',
		'.CodeMirror-activeline-background { background: light-dark(#f3f6f9, #1b2027) !important; }',
		'div.CodeMirror-selected { background: light-dark(#d9e2ec, #2b3440) !important; }',
		'.CodeMirror-focused div.CodeMirror-selected { background: light-dark(#b9cfe7, #33414f) !important; }',
		'.cm-s-default .cm-comment { color: light-dark(#a50, #7b8794) !important; }',
		'.cm-s-default .cm-keyword { color: light-dark(#708, #c792ea) !important; }',
		'.cm-s-default .cm-string { color: light-dark(#a11, #7ec699) !important; }',
		'.cm-s-default .cm-number { color: light-dark(#164, #f78c6c) !important; }',
		'.cm-s-default .cm-def { color: light-dark(#00f, #82aaff) !important; }',
		'.cm-s-default .cm-variable { color: light-dark(#1f2328, #e6e8ea) !important; }',
		'.cm-s-default .cm-variable-2 { color: light-dark(#05a, #82aaff) !important; }',
		'.cm-s-default .cm-variable-3, .cm-s-default .cm-type { color: light-dark(#085, #7fdbca) !important; }',
		'.cm-s-default .cm-operator { color: light-dark(#1f2328, #a8b3c2) !important; }',
		'.cm-s-default .cm-bracket { color: light-dark(#997, #8b98a9) !important; }',
		'.cm-s-default .cm-meta, .cm-s-default .cm-qualifier { color: light-dark(#555, #8b98a9) !important; }',
		'.cm-s-default .cm-builtin { color: light-dark(#30a, #c792ea) !important; }',
		'.cm-s-default .cm-tag { color: light-dark(#170, #7ec699) !important; }',
		'.cm-s-default .cm-attribute { color: light-dark(#00c, #82aaff) !important; }',
		'.CodeMirror-foldmarker { color: light-dark(#1f2328, #e6e8ea) !important; background: light-dark(#eef2f6, #262b33) !important; }'
	].join('\n');
	document.head.appendChild(style);
}

var _cmPromise = null;

function ensureCodeMirror() {
	if (_cmPromise) {
		return _cmPromise;
	}

	loadStyle(L.resource('daeuniverse/lib/codemirror.css'));
	loadStyle(L.resource('daeuniverse/addon/fold/foldgutter.css'));
	ensureEditorStyles();

	_cmPromise = loadScript(L.resource('daeuniverse/lib/codemirror.js'))
		.then(function() {
			return Promise.allSettled([
				loadScript(L.resource('daeuniverse/addon/edit/matchbrackets.js')),
				loadScript(L.resource('daeuniverse/addon/edit/closebrackets.js')),
				loadScript(L.resource('daeuniverse/addon/fold/foldcode.js')),
				loadScript(L.resource('daeuniverse/addon/fold/foldgutter.js')),
				loadScript(L.resource('daeuniverse/addon/fold/indent-fold.js')),
				loadScript(L.resource('daeuniverse/mode/dae/dae.js'))
			]).then(function(results) {
				var failed = results.find(function(result) { return result.status === 'rejected'; });
				if (failed) throw failed.reason;
			});
		})
		.then(function() {
			return window.CodeMirror;
		}).catch(function(err) {
			_cmPromise = null;
			throw err;
		});

	return _cmPromise;
}

function preloadCodeMirror() {
	if (window.requestIdleCallback) {
		requestIdleCallback(function() {
			ensureCodeMirror().catch(function() {});
		}, { timeout: 2000 });
	} else {
		setTimeout(function() {
			ensureCodeMirror().catch(function() {});
		}, 300);
	}
}

function formatEditor(ed) {
	var lines = ed.getValue().split('\n');
	for (var i = 0; i < lines.length; i++) {
		var quote = '', escaped = false;
		for (var j = 0; j < lines[i].length; j++) {
			var ch = lines[i].charAt(j);
			if (quote) {
				if (escaped) escaped = false;
				else if (ch === '\\') escaped = true;
				else if (ch === quote) quote = '';
			} else if (ch === '#') {
				break;
			} else if (ch === '"' || ch === "'") {
				quote = ch;
			}
		}
		// Indentation inside a multiline string is part of its value.
		if (quote) return false;
	}
	ed.operation(function() {
		var cursor = ed.getCursor();
		for (var i = 0; i < lines.length; i++) {
			if (/\S/.test(lines[i])) ed.indentLine(i, 'smart');
		}
		ed.setCursor(cursor);
	});
	return true;
}

function bindCodeMirrorToMap(m, onSaveCallback, showNotification) {
	if (!m || m._cmHooked) return;
	m._cmHooked = true;
	ensureEditorStyles();

	var origRenderContents = m.renderContents;
	m.renderContents = function() {
		return origRenderContents.apply(this, arguments).then(function(mapNode) {
			var target = mapNode || m.root || document.getElementById('cbi-' + m.config) || document;
			target.querySelectorAll('textarea').forEach(function(ta) {
				if (ta.dataset.cmInitialized === 'true' || ta._editor) return;

				if (ta.offsetParent !== null) {
					initCodeMirror(ta, onSaveCallback, showNotification);
				} else if (window.IntersectionObserver) {
					var row = ta.closest('.cbi-value') || ta;
					var io = new IntersectionObserver(function(entries) {
						if (entries[0] && entries[0].isIntersecting) {
							io.disconnect();
							initCodeMirror(ta, onSaveCallback, showNotification).then(function(editor) {
								if (editor) {
									requestAnimationFrame(function() {
										editor.refresh();
									});
								}
							});
						}
					});
					io.observe(row);
				} else {
					initCodeMirror(ta, onSaveCallback, showNotification);
				}
			});
			return mapNode;
		});
	};
}

function initCodeMirror(textarea, onSaveCallback, showNotification) {
	if (textarea.dataset.cmInitialized === 'true' || textarea._editor) {
		return Promise.resolve(textarea._editor);
	}
	textarea.dataset.cmInitialized = 'true';

	return ensureCodeMirror().then(function(CodeMirror) {
		var editor = CodeMirror.fromTextArea(textarea, {
			mode: 'dae',
			indentUnit: 4,
			tabSize: 4,
			styleActiveLine: true,
			lineNumbers: true,
			theme: 'default',
			lineWrapping: true,
			matchBrackets: true,
			autoCloseBrackets: true,
			foldGutter: true,
			gutters: ['CodeMirror-linenumbers', 'CodeMirror-foldgutter']
		});
		textarea._editor = editor;

		var syncTextarea = function() {
			textarea.value = editor.getValue();
			textarea.dispatchEvent(new Event('input', { bubbles: true }));
			textarea.dispatchEvent(new Event('change', { bubbles: true }));
			if (typeof onSaveCallback === 'function') {
				onSaveCallback(textarea.value);
			}
		};

		editor.on('change', syncTextarea);

		var formatBtn = E('button', {
			'type': 'button',
			'class': 'btn cbi-button cm-format-btn',
			'click': function() {
				try {
					if (formatEditor(editor) === false) {
						showNotification(null, E('p', _('Indentation left unchanged: multiline or incomplete string.')), 'warning');
						return;
					}
					syncTextarea();
					formatBtn.textContent = '\u2713 ' + _('Formatted');
					formatBtn.classList.add('cbi-button-positive');
					clearTimeout(formatBtn._resetTimer);
					formatBtn._resetTimer = setTimeout(function() {
						formatBtn.textContent = _('Format Code');
						formatBtn.classList.remove('cbi-button-positive');
					}, 1500);
				} catch (e) {
					console.error('Format failed:', e);
					showNotification(null, E('p', _('Failed to format code:') + ' ' + (e.message || e)), 'error');
				}
			}
		}, _('Format Code'));

		var toolbar = E('div', { 'class': 'daeu-editor-toolbar' }, [ formatBtn ]);

		var wrapper = editor.getWrapperElement();
		var holderClass = (textarea.rows && parseInt(textarea.rows, 10) < 20)
			? 'daeu-editor daeu-editor-compact'
			: 'daeu-editor';
		var holder = E('div', { 'class': holderClass });

		wrapper.parentNode.insertBefore(holder, wrapper);
		holder.appendChild(toolbar);
		holder.appendChild(wrapper);

		var row = textarea.closest('.cbi-value');
		if (row)
			row.classList.add('daeu-code-row');

		editor.refresh();

		if (window.IntersectionObserver) {
			var observer = new IntersectionObserver(function(entries) {
				for (var i = 0; i < entries.length; i++) {
					if (entries[i].isIntersecting) {
						editor.refresh();
					}
				}
			});
			observer.observe(wrapper);
		}

		var mapEl = textarea.closest('.cbi-map');
		if (mapEl) {
			var mapInst = (window.L && window.L.dom) ? window.L.dom.findClassInstance(mapEl) : null;
			if (mapInst && !mapInst._cmHooked) {
				bindCodeMirrorToMap(mapInst, onSaveCallback, showNotification);
			}
		}

		return editor;
	}).catch(function(err) {
		delete textarea.dataset.cmInitialized;
		throw err;
	});
}

return baseclass.extend({
	ensureCodeMirror: ensureCodeMirror,
	preloadCodeMirror: preloadCodeMirror,
	formatEditor: formatEditor,
	initCodeMirror: initCodeMirror,
	bindCodeMirrorToMap: bindCodeMirrorToMap
});
