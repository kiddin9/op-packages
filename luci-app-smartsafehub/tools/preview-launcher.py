#!/usr/bin/env python3
"""Local-only preview of the actual SmartSafeHub Apps launcher (r18+).
Run from the repository root, or pass --repo. No OpenWrt or npm required.
"""
import argparse
import html
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

BASE = '/cgi-bin/smartsafehub-app-launcher'
APPS = [
    ('retro-arcade', '레트로 아케이드', 'entertainment'),
    ('merge-it', 'Merge it', 'entertainment'),
    ('sudoku', 'Sudoku', 'entertainment'),
    ('block-puzzle', 'Block Puzzle', 'entertainment'),
    ('potion-sort', 'Potion Sort', 'entertainment'),
    ('image-studio', 'Image Studio', 'utilities'),
    ('pdf-studio', 'PDF Studio', 'utilities'),
    ('arcdrop', 'ArcDrop', 'utilities'),
    ('jarbis', '자비스', 'smart_home'),
    ('travelmate', 'Travelmate', 'network'),
    ('wake-on-lan', 'Wake-on-LAN', 'network'),
    ('network-usage-monitor', '네트워크 사용량 모니터', 'network'),
]
# Mirrors the Hub's fixed, reviewed native launch policy.
ADMIN = {
    'jarbis': ('smartsafehub', '#smarthome', 'jarbis'),
    'travelmate': ('luci', '/cgi-bin/luci/admin/services/travelmate', 'luci-app-travelmate'),
    'wake-on-lan': ('luci', '/cgi-bin/luci/admin/services/wol', 'luci-app-wol'),
    'network-usage-monitor': ('luci', '/cgi-bin/luci/admin/services/nlbw/display', 'luci-app-nlbwmon'),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--repo', type=Path, default=Path.cwd())
    parser.add_argument('--port', type=int, default=8088)
    parser.add_argument('--catalog', type=Path, help='JSON catalog exported from the router; use official Hub icon URLs directly')
    parser.add_argument('--empty', action='store_true', help='Preview all catalog apps as not installed')
    parser.add_argument('--four', action='store_true', help='Preview the first four games only (installed)')
    args = parser.parse_args()
    repo = args.repo.resolve()
    cgi = repo / 'root/www/cgi-bin/smartsafehub-app-launcher'
    assets = repo / 'root/usr/lib/smartsafehub/launcher'
    for f in (cgi, *(assets / x for x in ('page-start.html', 'page-end.html', 'style.css', 'launcher.mjs', 'qr.mjs', 'qr.svg'))):
        if not f.is_file():
            parser.error(f'Missing {f}; use the repository root after applying the r18 patch')
    if args.empty and args.four:
        parser.error('--empty and --four cannot be used together')
    # This is a design fixture, not an installation/approval authority. Only
    # catalog static and reviewed native apps are eligible; no arbitrary URL is used.
    def display_text(value, maximum):
        if not isinstance(value, str):
            return '-'
        value = re.sub(r'[\x00-\x1f\x7f]', ' ', value).strip()
        return value if value and len(value.encode('utf-8')) <= maximum else '-'

    def read_rows():
        def state(slug):
            return 'installed' if not args.empty and slug in {a[0] for a in APPS[:4]} else 'uninstalled'
        if not args.catalog:
            return [(slug, name, category, '-', '-', state(slug), 'admin' if slug in ADMIN else 'static') for slug, name, category in (APPS[:4] if args.four else APPS)]
        if args.catalog.stat().st_size > 131072:
            raise ValueError('catalog exceeds 128 KiB')
        data = json.loads(args.catalog.read_text(encoding='utf-8'))
        if not isinstance(data, dict) or data.get('schema') != 1 or not isinstance(data.get('apps'), list):
            raise ValueError('expected the router schema-1 catalog')
        rows, seen = [], set()
        for item in data['apps'][:100]:
            if not isinstance(item, dict):
                continue
            slug = item.get('id')
            if not isinstance(slug, str) or not re.fullmatch(r'[a-z0-9](?:[a-z0-9-]{0,78}[a-z0-9])?', slug) or slug in seen or slug in {'cgi-bin','luci-static','luci','ubus','smartsafehub'}:
                continue
            ui = item.get('web_ui')
            if item.get('runtime') != 'router' or item.get('installer') != 'apk':
                continue
            if slug == 'network-usage-monitor' and ui is None:
                ui = dict(zip(('type', 'path', 'package'), ADMIN[slug]))
            if not isinstance(ui, dict):
                continue
            kind = 'admin' if slug in ADMIN else 'static'
            if kind == 'admin':
                if tuple(ui.get(k) for k in ('type', 'path', 'package')) != ADMIN[slug]:
                    continue
            elif ui.get('type') != 'static' or ui.get('path') != f'/{slug}/' or ui.get('package') not in (slug, f'smartsafehub-app-{slug}'):
                continue
            pins = item.get('packages')
            if not isinstance(pins, list) or not any(isinstance(pin, dict) and pin.get('name') == ui.get('package') for pin in pins):
                continue
            if args.four and slug not in {a[0] for a in APPS[:4]}:
                continue
            name = display_text(item.get('name'), 480)
            category = item.get('category')
            if category not in ('entertainment','utilities','network','security','smart_home','other'):
                category = 'smart_home' if category == 'iot' or slug == 'jarbis' else 'network' if slug in ADMIN else 'other'
            icon = item.get('icon_image_url')
            if not isinstance(icon, str) or not re.fullmatch(r'https://www\.smartsafehub\.com/media/app-icons/[a-f0-9]{32}\.png', icon):
                icon = '-'
            rows.append((slug, slug if name == '-' else name, category, display_text(item.get('summary'),720), icon, state(slug), kind))
            seen.add(slug)
        return rows

    try:
        rows = read_rows()
    except (OSError, ValueError) as exc:
        parser.error(f'Cannot read catalog: {exc}')
    print(f'Preview: {len(rows)} apps, {sum(row[4] != "-" for row in rows)} official URLs', flush=True)
    with tempfile.TemporaryDirectory(prefix='ssh-preview-') as tmp:
        tmp = Path(tmp)
        def mock(name, source):
            p = tmp / name
            p.write_text('#!/bin/sh\n' + source + '\n', encoding='utf-8')
            p.chmod(0o700)
        mock('ubus', "printf '%s\\n' '{\"up\":true,\"l3_device\":\"br-lan\",\"ipv4-address\":[{\"address\":\"127.0.0.1\"}]}'")
        mock('ip', "printf '%s dev br-lan src 127.0.0.1\\n' \"$4\"")
        mock('jsonfilter', '''cat >/dev/null
case "$2" in
  '@.up') echo true;;
  '@.l3_device') echo br-lan;;
  '@["ipv4-address"][0].address'|'@["ipv4-address"][*].address') echo 127.0.0.1;;
  *) exit 0;;
esac''')
        (tmp / 'rows.tsv').write_text(''.join('\t'.join(row) + '\n' for row in rows), encoding='utf-8')
        mock('manager', '''case "$1" in
 launcher-store) cat "$PREVIEW_FIXTURES/rows.tsv";;
 *) exit 1;;
esac''')
        env = dict(os.environ, PATH=f'{tmp}:/usr/bin:/bin', PREVIEW_FIXTURES=str(tmp),
                   SMARTSAFEHUB_APPS_MANAGER_BIN=str(tmp / 'manager'),
                   SMARTSAFEHUB_LAUNCHER_JOBS_BIN=str(tmp / 'disabled-jobs'),
                   SMARTSAFEHUB_LAUNCHER_ASSETS=str(assets), HTTP_HOST='apps.smartsafehub.com',
                   SERVER_ADDR='127.0.0.1', REMOTE_ADDR='127.0.0.2', HTTPS='', QUERY_STRING='')
        class Handler(BaseHTTPRequestHandler):
            def do_HEAD(self): self.serve(False)
            def do_GET(self): self.serve(True)
            def serve(self, body):
                url = urlsplit(self.path)
                if url.query:
                    self.send_error(404); return
                if url.path == '/' or url.path == BASE:
                    path_info = ''
                elif re.fullmatch(re.escape(BASE) + r'/(style\.css|launcher\.mjs|qr\.mjs|qr\.svg)', url.path):
                    path_info = url.path[len(BASE):]
                elif url.path.startswith('/preview-app/'):
                    slug = url.path.removeprefix('/preview-app/').strip('/')
                    if slug not in {a[0] for a in rows if a[5] == 'installed'} and slug != 'manage':
                        self.send_error(404); return
                    text = ('<!doctype html><meta charset="utf-8"><title>Preview</title>'
                            '<h1>' + html.escape(slug) + '</h1><p>Local preview only. No real app is running.</p>'
                            '<a href="/">Back to Apps</a>').encode()
                    self.send_response(200); self.send_header('Content-Type', 'text/html; charset=utf-8')
                    self.send_header('Content-Length', str(len(text))); self.end_headers()
                    if body: self.wfile.write(text)
                    return
                else:
                    self.send_error(404); return
                try:
                    out = subprocess.run(['/bin/sh', str(cgi)], env=dict(env, REQUEST_METHOD='GET', PATH_INFO=path_info),
                                         capture_output=True, check=True, timeout=10).stdout
                    head, payload = out.split(b'\r\n\r\n', 1)
                    status = 200
                    headers = []
                    for line in head.decode('utf-8').split('\r\n'):
                        key, value = line.split(':', 1)
                        if key.lower() == 'status': status = int(value.strip().split()[0])
                        else: headers.append((key, value.strip()))
                    if not path_info:
                        # Prevent preview launch links from navigating to an actual router.
                        payload = payload.replace(b'href="http://127.0.0.1/#apps"', b'href="/preview-app/manage"')
                        for slug, (_, path, _) in ADMIN.items():
                            path = '/' + path if path.startswith('#') else path
                            payload = payload.replace(f'href="http://127.0.0.1{path}"'.encode(), f'href="/preview-app/{slug}"'.encode())
                        payload = payload.replace(b'href="http://127.0.0.1/', b'href="/preview-app/')
                    self.send_response(status)
                    for key, value in headers: self.send_header(key, value)
                    self.send_header('Content-Length', str(len(payload))); self.end_headers()
                    if body: self.wfile.write(payload)
                except (OSError, subprocess.SubprocessError, ValueError) as exc:
                    self.log_error('CGI failed: %s', exc); self.send_error(500)
        with ThreadingHTTPServer(('127.0.0.1', args.port), Handler) as server:
            print(f'Preview: http://127.0.0.1:{server.server_port}/ (Ctrl+C to stop)', flush=True)
            try: server.serve_forever()
            except KeyboardInterrupt: pass


if __name__ == '__main__':
    main()
