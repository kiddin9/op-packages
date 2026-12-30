import { useEffect, useRef } from 'preact/hooks';
import { AppsArtwork } from './AppsArtwork';
import type { VerifiedApp } from '../types/apps';
import { appsOffer } from '../utils/appsOffer';

interface AppsInstallDialogProps {
  app: VerifiedApp;
  /** The router has no account yet, so it holds the purchase itself. */
  accountRequired: boolean;
  disabled: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}

/** Shows the price and where the purchase is kept before anything is installed. */
export function AppsInstallDialog({ app, accountRequired, disabled, onCancel, onConfirm }: AppsInstallDialogProps) {
  const cancelRef = useRef<HTMLButtonElement>(null);
  const confirmRef = useRef<HTMLButtonElement>(null);
  const offer = appsOffer(app);

  useEffect(() => { cancelRef.current?.focus(); }, []);

  return (
    <div
      class="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/70 p-4"
      onClick={(event) => { if (event.target === event.currentTarget) onCancel(); }}
      role="presentation"
    >
      <div
        aria-labelledby="apps-install-title"
        aria-modal="true"
        class="max-h-full w-full max-w-md overflow-y-auto rounded-2xl border border-slate-200 bg-white p-5 shadow-xl"
        onKeyDown={(event) => {
          if (event.key === 'Escape') {
            event.preventDefault();
            onCancel();
          } else if (event.key === 'Tab') {
            // Keep keyboard focus on the two choices.
            event.preventDefault();
            (event.target === cancelRef.current && !disabled ? confirmRef : cancelRef).current?.focus();
          }
        }}
        role="dialog"
      >
        <h2 class="m-0 text-lg font-extrabold text-slate-950" id="apps-install-title">{offer === 'free' ? '앱 구매 확인' : '앱 설치 확인'}</h2>
        <div class="mt-4 flex min-w-0 items-center gap-3">
          <AppsArtwork app={app} />
          <div class="min-w-0">
            <p class="m-0 break-words text-base font-extrabold text-slate-950">{app.name}</p>
            {app.developerName ? <p class="mb-0 mt-0.5 break-words text-xs text-slate-500">{app.developerName}</p> : null}
          </div>
        </div>
        {offer !== 'plain' ? (
          <dl class="mb-0 mt-4 grid grid-cols-[4.5rem_minmax(0,1fr)] gap-x-4 gap-y-3 border-y border-slate-200 py-4 text-sm">
            <dt class="text-slate-500">가격</dt>
            <dd class="m-0">
              <strong class={`block text-2xl font-extrabold leading-tight ${offer === 'free' ? 'text-teal-700' : 'text-slate-950'}`}>{offer === 'free' ? '무료' : '구매함'}</strong>
              <span class="mt-1 block text-xs leading-5 text-slate-600">{offer === 'free' ? '요금이 청구되지 않으며 결제 수단도 필요 없습니다.' : '이미 구매한 앱이라 새로 구매하지 않습니다.'}</span>
            </dd>
            <dt class="text-slate-500">구매 기록</dt>
            <dd class="m-0">
              <strong class="block text-slate-950">{accountRequired ? '이 공유기' : '연결된 SmartSafeHub 계정'}</strong>
              <span class="block text-xs leading-5 text-slate-600">{accountRequired ? '나중에 계정을 연결하면 계정으로 옮겨집니다.' : '앱을 제거해도 다시 구매하지 않고 설치할 수 있습니다.'}</span>
            </dd>
          </dl>
        ) : null}
        <p class="mb-0 mt-4 text-xs leading-5 text-slate-600">설치하는 동안 공유기를 재부팅하지 마세요.</p>
        <div class="mt-5 flex flex-wrap justify-end gap-2">
          <button
            class="min-h-10 rounded-lg border border-slate-200 bg-white px-4 text-sm font-bold text-slate-700 transition hover:bg-slate-50"
            onClick={onCancel}
            ref={cancelRef}
            type="button"
          >취소</button>
          <button
            class="min-h-10 rounded-lg bg-teal-700 px-4 text-sm font-bold text-white transition hover:bg-teal-800 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-teal-200 disabled:opacity-50"
            disabled={disabled}
            onClick={onConfirm}
            ref={confirmRef}
            type="button"
          >{offer === 'free' ? '무료로 구매하고 설치' : '설치'}</button>
        </div>
      </div>
    </div>
  );
}
