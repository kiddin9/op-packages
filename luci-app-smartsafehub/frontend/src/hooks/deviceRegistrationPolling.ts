import type { DeviceRegistrationStatus } from '../api/smartsafehub';

export const PAIRING_SYNC_INTERVAL_MS = 30_000;

// A pairing code is the only reason to accelerate Hub synchronization.
// A job being accepted is not proof that the account has been connected.
export function shouldSyncPairing(
  status: DeviceRegistrationStatus,
  now: number,
  elapsedSinceRequest: number,
): boolean {
  if (!status.pairingCode || status.accountRegistered === true) return false;
  if (!status.pairingExpiresAt) return false;
  const expiresAt = Date.parse(status.pairingExpiresAt);
  if (!Number.isFinite(expiresAt) || expiresAt <= now) return false;
  if (status.operation?.phase === 'starting' || status.operation?.phase === 'running' ||
      status.pairingOperation?.phase === 'starting' || status.pairingOperation?.phase === 'running') return false;
  return elapsedSinceRequest >= PAIRING_SYNC_INTERVAL_MS;
}
