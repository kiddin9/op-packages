// SPDX-License-Identifier: Apache-2.0
'use strict';

// Preserve the feed launcher's original selection and write contract.
// Its shell fallback and restore paths have no output-size forecast.
export const forecast = null;

export function listText(value) {
	return join(' ', value);
};

export function zoneSections(ctx) {
	return ctx.get_all('firewall');
};
