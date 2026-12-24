// 把 zh_Hans 翻译表嵌入 Lua 测试环境：luci.i18n 模块和全局 translate 都按中文翻译，
// 断言的界面文本与中文用户实际看到的一致，同时间接校验 po 条目完整。
const fs = require('node:fs');
const path = require('node:path');

function unquote(value) {
    return value
        .replace(/\\n/g, '\n')
        .replace(/\\"/g, '"')
        .replace(/\\\\/g, '\\');
}

function luaQuote(value) {
    return JSON.stringify(value);
}

const po = fs.readFileSync(path.join(__dirname, '../../po/zh_Hans/minigate.po'), 'utf8');
const entries = [];
for (const match of po.matchAll(/^msgid "((?:\\.|[^"\\])*)"\nmsgstr "((?:\\.|[^"\\])*)"/gm)) {
    const msgid = unquote(match[1]);
    const msgstr = unquote(match[2]);
    if (msgid && msgstr) entries.push(`[${luaQuote(msgid)}]=${luaQuote(msgstr)}`);
}

// luajit 单条语句的 table constructor 有长度限制，按 40 条一批拆开后逐个合并
const chunks = [];
for (let i = 0; i < entries.length; i += 40) chunks.push(entries.slice(i, i + 40).join(','));
const prelude = [
    'local _mg_po = {}',
    ...chunks.map(chunk => `for k, v in pairs({${chunk}}) do _mg_po[k] = v end`),
    'function translate(s) return _mg_po[s] or s end',
    'function translatef(s, ...) return string.format(translate(s), ...) end',
    "package.preload['luci.i18n'] = function() return {translate=translate} end"
].join('\n');

module.exports = { prelude };
