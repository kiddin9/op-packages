import type { VerifiedApp } from '../types/apps';

/**
 * What installing this app means to the user. Display only: Hub still decides
 * on every install. `plain` covers older catalogs and apps that are not free.
 */
export type AppsOffer = 'owned' | 'free' | 'plain';

export function appsOffer(app: Pick<VerifiedApp, 'pricing' | 'purchased'>): AppsOffer {
  if (app.purchased === true) return 'owned';
  return app.pricing === 'free' ? 'free' : 'plain';
}

export function appsInstallLabel(offer: AppsOffer): string {
  return offer === 'free' ? '구매 후 설치' : '설치';
}
