import type { AppsCatalog, AppsInstallStatus } from '../types/apps';

const PENDING_READ_LIMIT = 6;
const PENDING_READ_DELAY_MS = 3_000;

export interface AppsUpdateReaders {
  fetchCatalog: () => Promise<AppsCatalog>;
  fetchStatus: () => Promise<AppsInstallStatus>;
  wait: (milliseconds: number) => Promise<void>;
}

/** Count only the apps that the Apps page lists with an update button. */
export function countAppUpdates(
  catalog: Pick<AppsCatalog, 'apps' | 'ready'> | null | undefined,
  status: Pick<AppsInstallStatus, 'installed' | 'ready'> | null | undefined,
): number | null {
  if (!catalog || catalog.ready === false || !status || status.ready === false) return null;
  return catalog.apps.filter((app) => status.installed[app.id]?.updateAvailable === true).length;
}

/** An install, update or restore in progress will change the count shortly. */
export function appsOperationRunning(status: Pick<AppsInstallStatus, 'job' | 'restore'> | null | undefined): boolean {
  return [status?.job?.phase, status?.restore?.phase].some((phase) => phase === 'starting' || phase === 'running');
}

/**
 * The router compares installed packages with its catalog snapshot, which is
 * lost on reboot. Refresh the catalog first, then scan the packages once.
 * Returns null when the result is not known, so callers keep the last count.
 */
export async function readAppsUpdateCount({ fetchCatalog, fetchStatus, wait }: AppsUpdateReaders): Promise<number | null> {
  let catalog = await fetchCatalog();
  for (let attempt = 0; catalog.refreshing && attempt < PENDING_READ_LIMIT; attempt += 1) {
    await wait(PENDING_READ_DELAY_MS);
    catalog = await fetchCatalog();
  }
  if (catalog.ready === false) return null;

  for (let attempt = 0; attempt <= PENDING_READ_LIMIT; attempt += 1) {
    if (attempt > 0) await wait(PENDING_READ_DELAY_MS);
    // The first scan after a reboot has no snapshot yet and reports an error.
    const status = await fetchStatus().catch(() => null);
    if (status && !status.refreshing) {
      return appsOperationRunning(status) ? null : countAppUpdates(catalog, status);
    }
  }
  return null;
}
