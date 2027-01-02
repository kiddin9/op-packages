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
	loadStyle(L.resource('daeuniverse/editor.css'));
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

function observeEditor(element, whenVisible, once) {
	if (!window.IntersectionObserver) return;
	var observer = new IntersectionObserver(function(entries) {
		if (!element.isConnected) return observer.disconnect();
		if (!entries.some(function(entry) { return entry.isIntersecting; })) return;
		if (once) observer.disconnect();
		whenVisible();
	});
	observer.observe(element);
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
					observeEditor(row, function() {
						initCodeMirror(ta, onSaveCallback, showNotification).then(function(editor) {
							if (editor) {
								requestAnimationFrame(function() {
									editor.refresh();
								});
							}
						});
					}, true);
				} else {
					initCodeMirror(ta, onSaveCallback, showNotification);
				}
			});
			return mapNode;
		});
	};
}

function formatToolbar(editor, syncTextarea, showNotification) {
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

	return E('div', { 'class': 'daeu-editor-toolbar' }, [ formatBtn ]);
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

		var toolbar = formatToolbar(editor, syncTextarea, showNotification);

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

		observeEditor(wrapper, function() { editor.refresh(); }, false);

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
	formatEditor: formatEditor,
	initCodeMirror: initCodeMirror,
	bindCodeMirrorToMap: bindCodeMirrorToMap
});
