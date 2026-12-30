import { useEffect, useRef, useState } from 'preact/hooks';

import { fetchAppsCatalog, fetchAppsStatus } from '../api/smartsafehub';
import type { AppsCatalog, AppsInstallStatus } from '../types/apps';
import { appsOperationRunning, countAppUpdates, readAppsUpdateCount } from '../utils/appsUpdates';

// A check scans the installed packages, so keep it rare on low-end routers and
// let the first screen load before starting it.
const CHECK_INTERVAL_MS = 30 * 60_000;
const RETRY_INTERVAL_MS = 5 * 60_000;
const INITIAL_DELAY_MS = 5_000;
const TICK_INTERVAL_MS = 60_000;

/** Number of apps with an update for the sidebar. The Apps page owns fresher data. */
export function useAppsUpdateCount(
  appsRoute: boolean,
  catalog: AppsCatalog | null,
  status: AppsInstallStatus | null,
): number {
  const [count, setCount] = useState(0);
  const nextCheckAt = useRef(0);

  useEffect(() => {
    if (!appsRoute) return;
    const current = countAppUpdates(catalog, status);
    if (current === null) return;
    setCount(current);
    // Leaving during an operation must not keep the old count for long.
    nextCheckAt.current = Date.now() + (appsOperationRunning(status) ? TICK_INTERVAL_MS : CHECK_INTERVAL_MS);
  }, [appsRoute, catalog, status]);

  useEffect(() => {
    if (appsRoute) return;

    const controller = new AbortController();
    const { signal } = controller;
    let running = false;

    const check = async () => {
      if (signal.aborted || running || document.visibilityState === 'hidden' ||
          Date.now() < nextCheckAt.current) return;
      running = true;
      let result: number | null = null;
      try {
        result = await readAppsUpdateCount({
          fetchCatalog: () => fetchAppsCatalog(signal),
          fetchStatus: () => fetchAppsStatus(signal),
          wait: (milliseconds) => new Promise((resolve, reject) => {
            const timer = window.setTimeout(resolve, milliseconds);
            signal.addEventListener('abort', () => {
              window.clearTimeout(timer);
              reject(new DOMException('Cancelled', 'AbortError'));
            }, { once: true });
          }),
        });
      } catch {
        // Best-effort indicator: keep the last known count and retry later.
      } finally {
        running = false;
      }
      if (signal.aborted) return;
      if (result !== null) setCount(result);
      nextCheckAt.current = Date.now() + (result === null ? RETRY_INTERVAL_MS : CHECK_INTERVAL_MS);
    };

    const onVisibilityChange = () => void check();
    const initial = window.setTimeout(() => void check(), INITIAL_DELAY_MS);
    const timer = window.setInterval(() => void check(), TICK_INTERVAL_MS);
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      controller.abort();
      window.clearTimeout(initial);
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, [appsRoute]);

  return count;
}
