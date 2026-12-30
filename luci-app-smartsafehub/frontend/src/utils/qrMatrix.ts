// The standalone launcher and the console share one offline encoder.
// @ts-expect-error The vendored JavaScript encoder has no TypeScript declarations.
import { encodeQr } from '../../../root/usr/lib/smartsafehub/launcher/qr.mjs';

export function createQrMatrix(value: string): boolean[][] {
  return encodeQr(new TextEncoder().encode(value));
}
