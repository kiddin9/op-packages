const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const root = path.resolve(__dirname, '..');
const po = path.join(root, 'po/zh_Hans/minigate.po');
const lmo = path.join(root, 'po/zh_Hans/minigate.lmo');

test('the committed lmo is byte-identical to a fresh build from the po catalog', () => {
    const out = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'minigate-lmo-')), 'out.lmo');
    const result = spawnSync('python3', [path.join(root, 'scripts/po2lmo.py'), po, out], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    assert.ok(fs.existsSync(lmo), 'po/zh_Hans/minigate.lmo must be committed for source installs');
    assert.ok(fs.readFileSync(lmo).equals(fs.readFileSync(out)),
        'po/zh_Hans/minigate.lmo is stale; regenerate it with scripts/po2lmo.py');
});

test('the release ipk ships the compiled translation and the language registration', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'minigate-ipk-'));
    const build = spawnSync('/bin/sh', [path.join(root, 'scripts/build-ipk.sh'), dir], { encoding: 'utf8' });
    assert.equal(build.status, 0, build.stderr);
    const ipk = build.stdout.trim().split('\n').pop();
    assert.ok(fs.existsSync(ipk), ipk);

    const list = spawnSync('tar', ['-tzf', ipk], { encoding: 'utf8' });
    assert.equal(list.status, 0, list.stderr);
    spawnSync('tar', ['-xzf', ipk, '-C', dir], { encoding: 'utf8' });
    const dataList = spawnSync('tar', ['-tzf', path.join(dir, 'data.tar.gz')], { encoding: 'utf8' });
    assert.equal(dataList.status, 0, dataList.stderr);
    assert.match(dataList.stdout, /usr\/lib\/lua\/luci\/i18n\/minigate\.zh-cn\.lmo/);
    assert.match(dataList.stdout, /etc\/uci-defaults\/luci-i18n-minigate-zh-cn/);

    const dataDir = path.join(dir, 'data');
    fs.mkdirSync(dataDir);
    const unpack = spawnSync('tar', ['-xzf', path.join(dir, 'data.tar.gz'), '-C', dataDir], { encoding: 'utf8' });
    assert.equal(unpack.status, 0, unpack.stderr);
    const packedLmo = path.join(dataDir, 'usr/lib/lua/luci/i18n/minigate.zh-cn.lmo');
    assert.ok(fs.statSync(packedLmo).size > 1000, 'lmo must not be empty');
    const registration = fs.readFileSync(path.join(dataDir, 'etc/uci-defaults/luci-i18n-minigate-zh-cn'), 'utf8');
    assert.match(registration, /uci set luci\.languages\.zh_cn='简体中文'/);
});

test('the source installer copies the translation and registers the language once', () => {
    const installer = fs.readFileSync(path.join(root, 'install.sh'), 'utf8');
    assert.match(installer, /cp "\$D\/po\/zh_Hans\/minigate\.lmo" \/usr\/lib\/lua\/luci\/i18n\/minigate\.zh-cn\.lmo/);
    assert.match(installer, /uci set luci\.languages\.zh_cn='简体中文'/);
    assert.match(installer, /uci commit luci/);
});
