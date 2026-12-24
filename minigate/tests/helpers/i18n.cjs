const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '../..');

function unquote(value) {
    return value
        .replace(/\\n/g, '\n')
        .replace(/\\"/g, '"')
        .replace(/\\\\/g, '\\');
}

function translations() {
    const po = fs.readFileSync(path.join(root, 'po/zh_Hans/minigate.po'), 'utf8');
    const map = new Map();
    for (const match of po.matchAll(/^msgid "((?:\\.|[^"\\])*)"\nmsgstr "((?:\\.|[^"\\])*)"/gm)) {
        const msgid = unquote(match[1]);
        const msgstr = unquote(match[2]);
        if (msgid) map.set(msgid, msgstr);
    }
    return map;
}

const catalog = translations();

function translateText(msgid) {
    return catalog.get(msgid) || msgid;
}

function jsString(value) {
    return `'${value.replace(/\\/g, '\\\\').replace(/'/g, "\\'").replace(/\n/g, '\\n').replace(/\r/g, '\\r').replace(/</g, '\\x3c').replace(/>/g, '\\x3e')}'`;
}

function render(source) {
    let rendered = source
        .replace(/\]\]\s*\.\.\s*jsq\(translate\("((?:\\.|[^"\\])*)"\)\)\s*\.\.\s*\[\[/g,
            (match, msgid) => jsString(translateText(unquote(msgid))))
        .replace(/\]\]\s*\.\.\s*translate\("((?:\\.|[^"\\])*)"\)\s*\.\.\s*\[\[/g,
            (match, msgid) => translateText(unquote(msgid)))
        .replace(/@@T:([^@]+)@@/g,
            (match, msgid) => translateText(msgid));
    const variables = new Map();
    for (const match of rendered.matchAll(/local\s+(t_\w+)\s*=\s*translate\("((?:\\.|[^"\\])*)"\)/g)) {
        variables.set(match[1], translateText(unquote(match[2])));
    }
    return rendered.replace(/<%=\s*(t_\w+)\s*%>/g,
        (match, name) => variables.get(name) || match);
}

function scriptFrom(source) {
    const rendered = render(source);
    const start = rendered.indexOf('<script type="text/javascript">');
    const end = rendered.indexOf('</script>', start);
    if (start < 0 || end < 0) throw new Error('script block not found');
    return rendered
        .slice(start + '<script type="text/javascript">'.length, end)
        .replace(/\]\]\s*\.\.\s*(\w+)\s*\.\.\s*\[\[/g, '$1');
}

module.exports = { render, scriptFrom, translateText };
