'use strict';
'require view';
'require poll';
'require harbor.common as harbor';

var Rpc = null, UI = null;
function t(s) { return _(s); }

function lineLevel(line) {
    if (/\bERROR\b|\[error\]/i.test(line)) return 'error';
    if (/\bWARN\b|\[warn\]/i.test(line)) return 'warn';
    if (/\bDEBUG\b|\[debug\]/i.test(line)) return 'debug';
    if (/\bINFO\b|\[info\]/i.test(line)) return 'info';
    return '';
}

function lineColor(level) {
    if (level === 'error') return '#ef4444';
    if (level === 'warn') return '#f59e0b';
    if (level === 'debug') return '#9ca3af';
    if (level === 'info') return '#3b82f6';
    return '';
}

return view.extend({
    load: function() {
        Rpc = harbor.HarborRpc;
        UI = harbor.HarborUI;
        return null;
    },

    render: function() {
        var rawLines = [];
        var lastRaw = '';
        var autoRefresh = true;
        var viewingHistory = false;
        var busy = false;

        var levelSel = E('select', { 'class': 'cbi-input-select', 'style': 'width:auto' }, [
            E('option', { 'value': '' }, t('All levels')),
            E('option', { 'value': 'error' }, 'ERROR'),
            E('option', { 'value': 'warn' }, 'WARN'),
            E('option', { 'value': 'info' }, 'INFO'),
            E('option', { 'value': 'debug' }, 'DEBUG')
        ]);
        var logNote = E('span', { 'class': 'harbor-meta' });
        var logBody = E('pre', { 'class': 'harbor-log', 'style': 'max-height:600px;overflow:auto;scroll-behavior:smooth' }, '');
        var toggleBtn = null;
        var histBtn = null;
        var clearBtn = null;

        function atBottom() {
            return logBody.scrollHeight - logBody.scrollTop - logBody.clientHeight < 24;
        }

        function renderLines(keepScroll) {
            var wasBottom = atBottom();
            var prevTop = logBody.scrollTop;
            var want = levelSel.value;
            var frag = document.createDocumentFragment();
            var shown = 0;
            rawLines.forEach(function(line) {
                var lvl = lineLevel(line);
                if (want && lvl !== want) return;
                var color = lineColor(lvl);
                frag.appendChild(E('div', color ? { 'style': 'color:' + color } : {}, line));
                shown++;
            });
            logBody.innerHTML = '';
            if (shown)
                logBody.appendChild(frag);
            else
                logBody.textContent = t('No logs');

            if (wasBottom || !keepScroll)
                logBody.scrollTop = logBody.scrollHeight;
            else
                logBody.scrollTop = prevTop;
        }

        function loadLogs(silent) {
            if (busy) return Promise.resolve();
            busy = true;
            if (!silent) logNote.textContent = t('Loading…');
            return Rpc.logs(300, viewingHistory ? 'history' : 'core').then(function(r) {
                if (!r || !r.ok) throw new Error('log_fetch_failed');
                if (histBtn) histBtn.disabled = !viewingHistory && !r.has_history;
                var lines = (r.lines || []).filter(function(l) { return String(l || '').trim() !== ''; });
                var joined = lines.join('\n');
                if (joined !== lastRaw) {
                    lastRaw = joined;
                    rawLines = lines;
                    renderLines(true);
                }
                if (!silent) logNote.textContent = '';
            }).catch(function() {
                if (!silent) logNote.textContent = t('Failed to load logs');
            }).finally(function() { busy = false; });
        }

        function clearLogs() {
            clearBtn.disabled = true;
            Rpc.clearLogs('core').then(function(r) {
                if (!r || !r.ok) throw new Error('log_clear_failed');
                viewingHistory = false;
                if (histBtn) { histBtn.textContent = t('History'); histBtn.disabled = true; }
                lastRaw = '';
                rawLines = [];
                logBody.textContent = t('No logs');
                logNote.textContent = t('Logs cleared');
            }).catch(function() {
                logNote.textContent = t('Failed to clear logs');
            }).finally(function() { clearBtn.disabled = false; });
        }

        toggleBtn = E('button', {
            'class': 'btn cbi-button',
            'click': function() {
                autoRefresh = !autoRefresh;
                toggleBtn.textContent = autoRefresh ? t('Pause') : t('Resume');
            }
        }, t('Pause'));

        histBtn = E('button', {
            'class': 'btn cbi-button',
            'disabled': true,
            'click': function() {
                viewingHistory = !viewingHistory;
                histBtn.textContent = viewingHistory ? t('Current') : t('History');
                lastRaw = '';
                loadLogs(false);
            }
        }, t('History'));

        levelSel.addEventListener('change', function() { renderLines(false); });

        var page = E('div', {}, [
            E('div', { 'class': 'harbor-head' }, [
                E('div', {}, [
                    E('h2', {}, t('Logs')),
                    E('div', { 'class': 'harbor-meta' }, t('Core runtime logs'))
                ]),
                E('div', { 'class': 'harbor-head-actions' }, [ UI.themeButton() ])
            ]),
            UI.card('', [
                E('div', { 'class': 'harbor-row', 'style': 'margin-bottom:10px;flex-wrap:wrap;gap:8px' }, [
                    levelSel,
                    toggleBtn,
                    histBtn,
                    E('button', { 'class': 'btn cbi-button', 'click': function() { logBody.scrollTo({ top: 0, behavior: 'smooth' }); } }, t('Top')),
                    E('button', { 'class': 'btn cbi-button', 'click': function() { logBody.scrollTo({ top: logBody.scrollHeight, behavior: 'smooth' }); } }, t('Bottom')),
                    clearBtn = UI.iconActionButton('trash', t('Clear logs'), clearLogs, { tone: 'red', anim: 'wiggle' }),
                    logNote
                ]),
                logBody
            ])
        ]);

        loadLogs(false);
        poll.add(function() {
            if (!autoRefresh || viewingHistory) return;
            return loadLogs(true);
        }, 2);
        return page;
    },

    handleSaveApply: null,
    handleSave: null,
    handleReset: null
});
