#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Offline Chromium layout regression. Requires Python Playwright and Chromium.
Run: python tests/browser/apps_launcher.py [--chromium /path/to/chromium]
"""
import argparse
import base64
import os
from pathlib import Path
import subprocess
import struct
import zlib
import tempfile

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / 'root/usr/lib/smartsafehub/launcher'
CGI = ROOT / 'root/www/cgi-bin/smartsafehub-app-launcher'
ICON_BASE = 'https://www.smartsafehub.com/media/app-icons/'
ICON_KEYS = {'arcdrop': 'a' * 32, 'retro-arcade': 'b' * 32, 'jarbis': 'c' * 32,
             'image-studio': 'd' * 32, 'network-usage-monitor': 'e' * 32}


def padded_png(transparent):
    # A square PNG with an inset rounded square, mimicking the actual edge issue.
    size, inset, radius = 128, 4, 29
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            dx = max(inset + radius - x, x - (size - 1 - inset - radius), 0)
            dy = max(inset + radius - y, y - (size - 1 - inset - radius), 0)
            inside = dx * dx + dy * dy <= radius * radius
            rows.extend((20, 110, 240, 255) if inside else (0, 0, 0, 0 if transparent else 255))

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', size, size, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(rows)) + chunk(b'IEND', b''))


def icon_responses(directory=None):
    result = {}
    for name, key in ICON_KEYS.items():
        if name == 'network-usage-monitor':
            continue  # Deliberately fail this URL to test the local fallback.
        source = directory / (name + '.png') if directory else None
        result[ICON_BASE + key + '.png'] = (source.read_bytes() if source and source.is_file()
                                             else padded_png(name != 'arcdrop'))
    return result


def verify_icon_pixels(page):
    # Inspect actual browser pixels, not just CSS declarations. A sentinel
    # backdrop exposes any remaining transparent padding in the rounded tile.
    for name in ('arcdrop', 'image-studio', 'retro-arcade', 'jarbis'):
        frame = page.locator(f'[data-id="{name}"] .icon-frame')
        frame.evaluate("el => el.style.backgroundColor = 'rgb(255, 0, 255)'")
        png = base64.b64encode(frame.screenshot()).decode('ascii')
        try:
            counts = page.evaluate("""async png => {
                const img = new Image();
                img.src = 'data:image/png;base64,' + png;
                await img.decode();
                const canvas = document.createElement('canvas');
                canvas.width = img.width; canvas.height = img.height;
                const ctx = canvas.getContext('2d'); ctx.drawImage(img, 0, 0);
                const {width: w, height: h} = canvas;
                const pixels = ctx.getImageData(0, 0, w, h).data;
                let backdrop = 0, black = 0;
                // Ignore the rounded mask's antialiased outermost pixels.
                const r = Math.min(w, h) * .25;
                for (let y = 2; y < h - 2; y++) {
                    for (let x = 2; x < w - 2; x++) {
                        const dx = Math.max(r - x, x - (w - 1 - r), 0);
                        const dy = Math.max(r - y, y - (h - 1 - r), 0);
                        if (dx * dx + dy * dy > (r - 2) ** 2) continue;
                        const i = (y * w + x) * 4;
                        const [red, green, blue] = pixels.subarray(i, i + 3);
                        if (red > 245 && green < 10 && blue > 245) backdrop++;
                        if (Math.max(red, green, blue) < 8) black++;
                    }
                }
                return {backdrop, black};
            }""", png)
            assert counts['backdrop'] == 0, (name, counts)
            if name == 'arcdrop':
                assert counts['black'] == 0, (name, counts)
        finally:
            frame.evaluate("el => el.style.removeProperty('background-color')")
    page.evaluate('window.scrollTo(0,0)')


def fixture():
    # Actual CGI with a fake LAN and fixed app metadata; no network or installs.
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        scripts = {
            'ubus': "echo '{}'",
            'ip': 'echo "$4 dev br-lan src 192.168.1.1"',
            'jsonfilter': '''cat >/dev/null
case "$2" in
  '@.up') echo true;;
  '@.l3_device') echo br-lan;;
  '@["ipv4-address"][0].address'|'@["ipv4-address"][*].address') echo 192.168.1.1;;
esac''',
            'manager': '''[ "$1" = launcher-store ] || exit 1
cat "$ROWS"''',
        }
        for name, source in scripts.items():
            path = tmp / name
            path.write_text('#!/bin/sh\n' + source + '\n')
            path.chmod(0o700)
        rows = [
            ('arcdrop', 'ArcDrop', 'utilities',
             '같은 네트워크의 기기끼리 파일을 직접 전송합니다.', 'installed', 'static'),
            ('retro-arcade', '레트로 아케이드', 'entertainment',
             '클래식 게임을 브라우저에서 즐기세요.', 'installed', 'static'),
            ('jarbis', '자비스 - 당신의 AI 집사', 'smart_home',
             '스마트 기기를 연결하고 제어합니다.', 'installed', 'admin'),
            ('network-usage-monitor', '네트워크 사용량 모니터', 'network',
             '연결된 기기의 사용량을 확인하세요.', 'uninstalled', 'admin'),
            ('image-studio', 'Image Studio', 'utilities',
             '브라우저에서 이미지를 편집하세요.', 'uninstalled', 'static'),
            ('security-test', 'Security test', 'security', 'Security tools', 'unavailable', 'static'),
            ('other-test', 'Other test', 'other', 'Other tools', 'uninstalled', 'static'),
        ]
        rows_path = tmp / 'rows'
        rows_path.write_text(''.join('\t'.join((a, b, c, d,
                                                  ICON_BASE + ICON_KEYS[a] + '.png' if a in ICON_KEYS else '-',
                                                  e, f)) + '\n' for a, b, c, d, e, f in rows))
        env = dict(os.environ, PATH=f'{tmp}:{os.environ["PATH"]}', ROWS=str(rows_path),
                   SMARTSAFEHUB_APPS_MANAGER_BIN=str(tmp / 'manager'),
                   SMARTSAFEHUB_LAUNCHER_JOBS_BIN=str(tmp / 'disabled'),
                   SMARTSAFEHUB_LAUNCHER_ASSETS=str(ASSETS), REQUEST_METHOD='GET', PATH_INFO='',
                   QUERY_STRING='', HTTP_HOST='apps.smartsafehub.com', SERVER_ADDR='192.168.1.1',
                   REMOTE_ADDR='192.168.1.2', HTTPS='')
        data = subprocess.check_output(['sh', str(CGI)], env=env)
    headers, payload = data.split(b'\r\n\r\n', 1)
    assert b'Content-Type: text/html' in headers
    html = payload.decode()
    # Inline exact assets for offline layout testing only, not production CSP testing.
    html = html.replace('<link rel="stylesheet" href="/cgi-bin/smartsafehub-app-launcher/style.css">',
                        '<style>' + (ASSETS / 'style.css').read_text() + '</style>')
    html = html.replace('<script type="module" src="/cgi-bin/smartsafehub-app-launcher/launcher.mjs"></script>',
                        '<script type="module">' + (ASSETS / 'launcher.mjs').read_text().replace(
                            "import('./qr.mjs')", "Promise.resolve({encodeQr})") + '\n' + (ASSETS / 'qr.mjs').read_text() + '</script>')
    return html


def verify_status_and_theme(page, lang, theme):
    expected = {
        'installed': ('설치됨', 'Installed', 'インストール済み'),
        'uninstalled': ('미설치', 'Not installed', '未インストール'),
        'unavailable': ('확인 필요', 'Needs attention', '要確認'),
    }
    language_index = ('ko', 'en', 'ja').index(lang)
    for status, labels in expected.items():
        for card in page.locator(f'.app-card[data-status="{status}"]').all():
            badge = card.locator('.app-status')
            assert badge.locator('span[data-i18n]').text_content() == labels[language_index]
            assert badge.locator('svg').is_visible()
            assert badge.evaluate("el => getComputedStyle(el).fontSize === '12px'")
            assert badge.evaluate('el => el.scrollWidth <= el.clientWidth + 1')
    colors = page.evaluate("""() => {
        const styles = el => {
            const {color, backgroundColor} = getComputedStyle(el);
            return {color, backgroundColor};
        };
        return ['installed', 'uninstalled', 'unavailable'].map(status => {
            const card = document.querySelector(`[data-status="${status}"]`);
            return {badge: styles(card.querySelector('.app-status')), launch: styles(card.querySelector('.launch'))};
        });
    }""")

    def luminance(rgb):
        values = [int(value) / 255 for value in rgb.removeprefix('rgb(').removesuffix(')').split(',')]
        linear = [v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4 for v in values]
        return sum(v * w for v, w in zip(linear, (.2126, .7152, .0722)))

    for item in colors:
        for style in item.values():
            hi, lo = sorted((luminance(style['color']), luminance(style['backgroundColor'])), reverse=True)
            assert (hi + .05) / (lo + .05) >= 4.5, style
    assert len({item['badge']['backgroundColor'] for item in colors}) == 3
    assert colors[0]['launch']['backgroundColor'] != colors[1]['launch']['backgroundColor']
    assert colors[0]['launch']['color'] == 'rgb(255, 255, 255)'
    page.evaluate('delete document.documentElement.dataset.theme')
    assert page.locator('#theme .theme-sun').is_visible() == (theme == 'dark')
    assert page.locator('#theme .theme-moon').is_visible() == (theme == 'light')
    assert page.locator('#theme svg:visible').bounding_box()['width'] == 22
    page.locator('#theme').click()
    assert page.locator('#theme .theme-sun').is_visible() == (theme == 'light')
    assert page.locator('#theme .theme-moon').is_visible() == (theme == 'dark')
    page.locator('#theme').click()
    assert page.locator('#theme .theme-sun').is_visible() == (theme == 'dark')
    assert page.locator('#theme .theme-moon').is_visible() == (theme == 'light')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--chromium')
    parser.add_argument('--screenshot', type=Path)
    parser.add_argument('--icons-dir', type=Path, help='Optional local PNGs for visual verification')
    args = parser.parse_args()
    html = fixture()
    icons = icon_responses(args.icons_dir)
    count = 0
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path=args.chromium, args=['--no-sandbox'])
        for width in (320, 360, 375, 393, 430, 480, 768, 1440):
            for lang in ('ko', 'en', 'ja'):
                for theme in ('light', 'dark'):
                    page = browser.new_page(viewport={'width': width, 'height': 700 if width <= 480 else 900},
                                            is_mobile=width <= 480, has_touch=width <= 480,
                                            color_scheme=theme, locale=lang)
                    def serve_icon(route):
                        data = icons.get(route.request.url)
                        if data is None:
                            route.fulfill(status=404, body='')
                        else:
                            route.fulfill(content_type='image/png', body=data)

                    page.route(ICON_BASE + '**', serve_icon)
                    page.set_content(html)
                    page.locator('.official-icon').evaluate_all("els => els.forEach(el => el.loading = 'eager')")
                    page.wait_for_function("document.querySelectorAll('.icon-frame.has-official').length === 4")
                    page.wait_for_selector('[data-id="network-usage-monitor"] .official-icon', state='hidden')
                    assert page.locator('[data-id="network-usage-monitor"] .app-icon').is_visible()
                    assert page.locator('[data-id="other-test"] .app-icon').is_visible()
                    for frame in page.locator('.icon-frame.has-official').all():
                        assert frame.locator('.official-icon').is_visible()
                        assert not frame.locator('.app-icon').is_visible()
                        assert frame.evaluate("el => getComputedStyle(el).overflow === 'hidden'")
                        assert frame.evaluate("el => getComputedStyle(el).borderRadius === '25%'")
                        assert frame.locator('.official-icon').evaluate(
                            "el => getComputedStyle(el).borderWidth === '0px' && "
                            "el.getBoundingClientRect().width >= el.parentElement.clientWidth * 1.11")
                        if width <= 480:
                            assert frame.evaluate('el => el.clientWidth === el.parentElement.clientWidth')
                            assert frame.evaluate('el => el.clientHeight === el.parentElement.clientHeight')
                            assert frame.evaluate("el => getComputedStyle(el.parentElement).backgroundImage === 'none'")
                    page.wait_for_selector('.favorite:not([hidden])')
                    page.select_option('#language', lang)
                    page.evaluate('document.documentElement.dataset.theme = ' + repr(theme))
                    assert page.evaluate('document.documentElement.scrollWidth <= innerWidth'), (width, lang, theme)
                    assert page.locator('.app-card:visible').count() == 7
                    verify_status_and_theme(page, lang, theme)
                    assert page.locator('#language-flag').text_content() == {
                        'ko': '🇰🇷', 'en': '🇺🇸', 'ja': '🇯🇵'}[lang]
                    assert page.locator('#share').get_attribute('aria-label') == {
                        'ko': '공유', 'en': 'Share', 'ja': '共有'}[lang]
                    assert page.locator('#language-flag').is_visible()
                    assert page.locator('#language').evaluate(
                        "el => getComputedStyle(el).opacity === '0' && getComputedStyle(el).fontSize === '16px'")
                    for selector in ('.language-control', '#language'):
                        bounds = page.locator(selector).bounding_box()
                        assert bounds['width'] >= 44 and bounds['height'] >= 44
                    assert page.locator('#language').evaluate(
                        'el => { const r = el.getBoundingClientRect(); '
                        'return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2) === el; }')
                    if width <= 480:
                        brand = page.locator('.brand').bounding_box()
                        actions = page.locator('.header-actions').bounding_box()
                        assert brand['x'] + brand['width'] <= actions['x'] + 1, (width, lang, theme)
                        assert abs(brand['y'] + brand['height'] / 2 - actions['y'] - actions['height'] / 2) < 2
                        assert page.locator('.brand-text').evaluate('el => el.scrollWidth <= el.clientWidth + 1')
                        assert page.locator('#language-flag').is_visible()
                        assert not page.locator('.share-label').is_visible()
                        assert page.locator('#language').evaluate("el => getComputedStyle(el).fontSize") == '16px'
                        for selector in ('#language', '#theme', '#share'):
                            assert page.locator(selector).bounding_box()['width'] >= 44
                        assert page.locator('.hero').bounding_box()['height'] <= 125
                        assert page.locator('.app-card').first.bounding_box()['y'] < 540, (width, lang, theme)
                        for selector in ('#language', '#theme', '#share', '#sort', '.favorite',
                                         '#open-filter', '[data-view]'):
                            for element in page.locator(selector).all():
                                assert element.bounding_box()['height'] >= 44, (width, lang, selector)
                        assert page.locator('#search').evaluate("el => getComputedStyle(el).fontSize") == '16px'
                        assert page.locator('#browse-tabs').evaluate('el => el.scrollWidth <= el.clientWidth')
                        assert page.locator('.sort-symbol').is_visible()
                        assert not page.locator('.filter-label').is_visible()
                        assert page.locator('.app-card').first.bounding_box()['width'] >= width - 28
                        assert page.locator('.app-name').evaluate_all(
                            'els => els.every(el => el.scrollWidth <= el.clientWidth + 1)')
                    else:
                        assert page.locator('.hero p').is_visible()
                        assert page.locator('.share-label').is_visible()
                    if (width, lang, theme) == (1440, 'ko', 'dark'):
                        page.locator('#language').focus()
                        assert page.locator('.language-control').evaluate(
                            "el => getComputedStyle(el).outlineStyle === 'solid'")
                        page.locator('#language').press('ArrowDown')
                        assert page.locator('#language-flag').text_content() == '🇺🇸'
                        page.locator('#language').press('ArrowUp')
                        assert page.locator('#language-flag').text_content() == '🇰🇷'
                        page.locator('#share').click()
                        assert page.locator('#share-dialog').is_visible()
                        page.locator('#share-code').wait_for(state='visible', timeout=3000)
                        direct_url = page.locator('#share-url').input_value()
                        assert direct_url.endswith('/cgi-bin/smartsafehub-app-launcher')
                        assert page.locator('#share-code').get_attribute('aria-label') == direct_url
                        page.locator('#share-direct').uncheck()
                        assert page.locator('#share-url').input_value() == 'http://apps.smartsafehub.com/'
                        assert page.locator('#share-domain').is_visible()
                        page.locator('#share-direct').check()
                        page.locator('#close-share').click()
                    if width in (393, 1440) and lang == 'ko' and theme == 'dark':
                        verify_icon_pixels(page)
                    if args.screenshot and (width, lang, theme) == (393, 'ko', 'dark'):
                        page.evaluate('window.scrollTo(0,0)')
                        page.screenshot(path=str(args.screenshot))
                    page.locator('#open-filter').click()
                    panel = page.locator('#filter-dialog')
                    assert panel.is_visible()
                    bounds = panel.bounding_box()
                    assert bounds['x'] >= 0 and bounds['x'] + bounds['width'] <= width + 1
                    assert bounds['y'] >= 0 and bounds['y'] + bounds['height'] <= page.viewport_size['height'] + 1
                    assert panel.evaluate('el => el.scrollWidth <= el.clientWidth + 1')
                    if width <= 480:
                        assert abs(bounds['width'] - width) <= 1
                        assert abs(bounds['y'] + bounds['height'] - page.viewport_size['height']) <= 1
                    if args.screenshot and (width, lang, theme) == (393, 'ko', 'dark'):
                        page.screenshot(path=str(args.screenshot.with_name(args.screenshot.stem + '-filter.png')))
                    page.locator('[data-status-filter="uninstalled"]').check()
                    page.locator('#close-filter').click()
                    assert page.locator('.app-card:visible').count() == 7
                    assert page.locator('#filter-count').is_hidden()
                    if width in (393, 1440) and lang == 'ko' and theme == 'dark':
                        page.locator('[data-view="mine"]').click()
                        assert page.locator('.app-card:visible').count() == 4
                        page.locator('#open-filter').click()
                        assert page.locator('[data-status-filter="uninstalled"]').is_disabled()
                        assert page.locator('[data-status-filter="installed"]').is_checked()
                        page.locator('#close-filter').click()
                        page.locator('[data-view="all"]').click()
                        page.locator('#open-filter').click()
                        page.locator('[data-status-filter="uninstalled"]').check()
                        page.locator('[data-category-filter="utilities"]').check()
                        page.locator('#apply-filter').click()
                        assert page.locator('.app-card:visible').count() == 1
                        assert page.locator('[data-id="image-studio"]').is_visible()
                        assert page.locator('#filter-count').text_content() == '2'
                        assert page.locator('#active-filters').is_visible()
                        assert page.locator('#install-hint').is_visible()
                        page.locator('#open-filter').click()
                        page.locator('#reset-filter').click()
                        page.keyboard.press('Escape')
                        assert page.locator('#filter-count').text_content() == '2'
                        page.locator('#clear-filters').click()
                        assert page.locator('.app-card:visible').count() == 7
                        page.locator('#search').fill('ArcDrop')
                        assert page.locator('.app-card:visible').count() == 1
                        page.locator('#search').fill('')
                        page.locator('.favorite').first.click()
                        page.locator('[data-view="favorite"]').click()
                        assert page.locator('.app-card:visible').count() == 1
                        page.locator('[data-view="recent"]').click()
                        assert page.locator('.app-card:visible').count() == 0
                        page.locator('#reset').click()
                        # Serve the new tab locally, including its first request.
                        page.locator('#search').fill('ArcDrop')
                        link = page.locator('[data-id="arcdrop"] .app')
                        url = link.get_attribute('href')
                        page.context.route(url, lambda route: route.fulfill(content_type='text/html', body='ArcDrop'))
                        launcher_url = page.url
                        with page.context.expect_page(timeout=5000) as opened:
                            link.locator('.launch').click()
                        app = opened.value
                        app.wait_for_url(url)
                        assert app.evaluate('window.opener === null')
                        app.close()
                        assert page.url == launcher_url
                        assert page.locator('#search').input_value() == 'ArcDrop'
                        page.locator('#search').fill('')
                        page.locator('[data-view="recent"]').click()
                        assert page.locator('.app-card:visible').count() == 1
                        assert page.locator('[data-id="arcdrop"]').is_visible()
                        page.locator('[data-view="all"]').click()
                        assert page.locator('.app-card:visible').count() == 7
                        page.locator('#share').click()
                        assert page.locator('#share-dialog').is_visible()
                        page.locator('#share-code').wait_for(state='visible', timeout=3000)
                        direct_url = page.locator('#share-url').input_value()
                        assert direct_url.endswith('/cgi-bin/smartsafehub-app-launcher')
                        assert page.locator('#share-code').get_attribute('aria-label') == direct_url
                        page.locator('#share-direct').uncheck()
                        assert page.locator('#share-url').input_value() == 'http://apps.smartsafehub.com/'
                        assert page.locator('#share-domain').is_visible()
                        page.locator('#share-direct').check()
                        page.locator('#close-share').click()
                    count += 1
                    print(f"PASS: {width}px {lang} {theme}", flush=True)
                    page.close()
        browser.close()
    print(f'PASS: {count} viewport/language/theme combinations')


if __name__ == '__main__':
    main()
