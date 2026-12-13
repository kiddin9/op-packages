/** Only reviewed same-origin routes. A static app owns exactly /<app-id>/. */
const RESERVED_STATIC_IDS = new Set(['cgi-bin', 'luci-static', 'luci', 'ubus', 'smartsafehub']);

export function approvedAppPath(id: string, webUi: { type: string; path: string } | null | undefined): string | null {
  if (!webUi || typeof webUi.path !== 'string' || webUi.path.length > 160 || /\s/.test(webUi.path)) return null;
  if (webUi.type === 'smartsafehub') return id === 'jarbis' && webUi.path === '#smarthome' ? '#smarthome' : null;
  if (webUi.type === 'static') {
    return typeof id === 'string' && !/[^a-z0-9-]/.test(id) &&
      /^[a-z0-9](?:[a-z0-9-]{0,78}[a-z0-9])?$/.test(id) && !RESERVED_STATIC_IDS.has(id) &&
      webUi.path === `/${id}/` ? webUi.path : null;
  }
  if (webUi.type !== 'luci') return null;
  return /^\/cgi-bin\/luci\/admin\/[a-z0-9_-]+(?:\/[a-z0-9_-]+)*$/.test(webUi.path) ? webUi.path : null;
}
