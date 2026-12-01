import { useCallback, useEffect, useRef, useState } from 'preact/hooks';

import {
  fetchDeviceRegistrationStatus,
  refreshDeviceRegistrationStatus,
  requestDevicePairingCode,
  type DeviceRegistrationStatus,
} from '../api/smartsafehub';

import { shouldSyncPairing } from './deviceRegistrationPolling';

const LOCAL_STATUS_POLL_INTERVAL_MS = 5_000;

export function useDeviceRegistration(enabled: boolean) {
  const [data, setData] = useState<DeviceRegistrationStatus | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [syncError, setSyncError] = useState<string | null>(null);
  const [loading, setLoading] = useState(enabled);
  const [refreshing, setRefreshing] = useState(false);
  const [pairingBusy, setPairingBusy] = useState(false);
  const refreshPromiseRef = useRef<Promise<DeviceRegistrationStatus | null> | null>(null);
  const pairingRequestRef = useRef(false);
  const lastPairingSync = useRef(-Infinity);
  const requestGeneration = useRef(0);
  const mounted = useRef(true);
  const commitStatus = useCallback((status: DeviceRegistrationStatus, generation: number) => {
    if (!mounted.current || generation !== requestGeneration.current) return false;
    setData(status);
    setError(null);
    setLoading(false);
    return true;
  }, []);

  const refresh = useCallback((): Promise<DeviceRegistrationStatus | null> => {
    if (!enabled) {
      return Promise.resolve(null);
    }

    if (refreshPromiseRef.current) {
      return refreshPromiseRef.current;
    }

    const generation = ++requestGeneration.current;
    setSyncError(null);
    setRefreshing(true);
    const task = (async () => {
      try {
        const status = await refreshDeviceRegistrationStatus();
        if (commitStatus(status, generation)) setSyncError(null);
        return status;
      }
      catch {
        // Hub synchronization is best-effort for this local page. The device
        // helper may already have persisted a newer account state, so recover
        // that state without blocking or rolling back the visible UI.
        const localStatus = await fetchDeviceRegistrationStatus().catch(() => null);
        if (localStatus) {
          commitStatus(localStatus, generation);
        }
        if (mounted.current && generation === requestGeneration.current)
          setSyncError('SmartSafeHub 서버의 최신 상태 확인이 지연되고 있습니다.');
        return localStatus;
      }
      finally {
        if (mounted.current) setRefreshing(false);
        refreshPromiseRef.current = null;
      }
    })();

    refreshPromiseRef.current = task;
    return task;
  }, [enabled, commitStatus]);

  const requestPairing = useCallback(async () => {
    const generation = ++requestGeneration.current;
    pairingRequestRef.current = true;
    setPairingBusy(true);
    try {
      const status = await requestDevicePairingCode();
      if (commitStatus(status, generation)) setSyncError(null);
      return status;
    }
    finally {
      pairingRequestRef.current = false;
      setPairingBusy(false);
    }
  }, [commitStatus]);

  useEffect(() => {
    if (!enabled) {
      return;
    }

    let active = true;
    mounted.current = true;
    const generation = ++requestGeneration.current;
    setLoading(true);
    setError(null);
    setSyncError(null);

    // Render the router-local state first. Hub availability must not gate the
    // SmartSafeHub account page; the cloud check continues in the background.
    void fetchDeviceRegistrationStatus()
      .then((localStatus) => {
        if (!active) return;
        if (commitStatus(localStatus, generation)) setLoading(false);
        void refresh();
      })
      .catch(() => {
        if (!active) return;
        if (generation === requestGeneration.current) {
          setError('기기 등록 상태를 확인하지 못했습니다.');
          setLoading(false);
        }
        void refresh();
      });

    return () => {
      active = false;
      requestGeneration.current += 1;
    };
  }, [enabled, refresh, commitStatus]);

  useEffect(() => {
    if (!enabled) return;

    let active = true;
    let reading = false;
    const poll = async () => {
      if (!active || reading || document.hidden ||
          refreshPromiseRef.current || pairingRequestRef.current) return;
      reading = true;
      const generation = ++requestGeneration.current;
      try {
        const localStatus = await fetchDeviceRegistrationStatus();
        if (!active || !commitStatus(localStatus, generation)) return;
        setSyncError(null);
        // Polling the local snapshot alone cannot observe website approval.
        // Ask the existing detached sync worker to check Hub while a code is
        // valid, with the same 30s cadence as its server-side job cache.
        if (document.visibilityState !== 'hidden' && !pairingRequestRef.current &&
            shouldSyncPairing(localStatus, Date.now(), performance.now() - lastPairingSync.current)) {
          lastPairingSync.current = performance.now();
          await refresh();
        }
      }
      catch {
        // Periodic local reads are best-effort; explicit refresh reports errors.
      }
      finally {
        reading = false;
      }
    };

    const timer = window.setInterval(() => void poll(), LOCAL_STATUS_POLL_INTERVAL_MS);
    const onVisibilityChange = () => {
      if (document.visibilityState === 'visible') void poll();
    };
    document.addEventListener('visibilitychange', onVisibilityChange);
    return () => {
      active = false;
      window.clearInterval(timer);
      document.removeEventListener('visibilitychange', onVisibilityChange);
    };
  }, [enabled, commitStatus, refresh]);

  useEffect(() => () => { mounted.current = false; }, []);

  return {
    data,
    error,
    loading,
    pairingBusy,
    refresh,
    refreshing,
    requestPairing,
    syncError,
  };
}
