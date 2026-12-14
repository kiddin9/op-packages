// SPDX-License-Identifier: Apache-2.0
'use strict';

// Shared transaction for host fixtures and disposable installed-layout tests.
import { fixtureUci, installedUci, observeUci, inspectUci, decimal, toggleTarget, writeUci } from './direct.uc';
import { fixtureState, installedState, withLock, readGeneration, bumpGeneration, hasBaseline, readBaseline, saveBaseline, dropBaseline } from './state.uc';
import { readReloadIntent, saveReloadIntent, clearReloadIntent } from './state.uc';

function begin(uci, state, action, hooks, expected) {
	if (action == 'restore' && !hasBaseline(state))
		return { changed: false };

	const savedIntent = readReloadIntent(state);
	const pendingReload = savedIntent?.generation === readGeneration(state) ? savedIntent : null;
	const view = inspectUci(uci, pendingReload, expected);
	if (view.error)
		return view;
	const previous = view.previous, identity = view.identity, binding = view.binding;
	let baseline = readBaseline(state, binding);
	if (action == 'restore' && baseline === null)
		return { error: 'restore_raced' };
	const off = toggleTarget(previous, false);
	const target = action == 'enable' ? toggleTarget(previous, true) :
	               (action == 'restore' && previous !== off ? baseline : off);
	const changed = previous !== target;
	// Restore never replays old operator bits. Explicit Disable intentionally
	// clears just bit zero even when an operator has changed the other bits.
	if (action == 'restore' && decimal(off) != decimal(baseline))
		return { error: 'baseline_value_mismatch' };
	if (action == 'enable' && changed && baseline !== null && decimal(baseline) != decimal(off))
		return { error: 'baseline_value_mismatch' };

	let reload = changed || (action != 'enable' && baseline !== null);
	const sameIntent = savedIntent && identity === savedIntent.identity && baseline === savedIntent.baseline;
	const committedTarget = sameIntent && decimal(previous) == decimal(savedIntent.target);
	if (pendingReload) {
		// Publication precedes commit. Either value can be the committed
		// state at interruption, including after a failed reload rollback.
		const compatible = sameIntent && (committedTarget || decimal(previous) == decimal(pendingReload.previous));
		if (!compatible && action === pendingReload.action)
			return { error: 'wan_zone_identity_changed' };
		reload = reload || compatible;
	} else if (savedIntent) {
		// A retry can exit after bumping generation and before replacing intent.
		// Reload the verified target with a fresh plan, without claiming old UCI staging.
		if (committedTarget)
			reload = true;
		else
			clearReloadIntent(state, savedIntent.generation);
	}

	// Even a restore retry without a UCI write supersedes older intent.
	const generation = bumpGeneration(state);
	if (action == 'enable' && baseline === null) {
		saveBaseline(state, off, binding);
		baseline = off;
	}
	if (!reload)
		return { changed: false };

	const plan = { action, changed, generation, previous, target, baseline, identity, binding, reload };
	saveReloadIntent(state, plan);
	if (changed) {
		const result = writeUci(uci, previous, target, identity, hooks);
		if (result.error === 'commit_unverified')
			return { ...plan, commitUnverified: true };
		if (result.error)
			return result;
	}
	return plan;
}

function stillOwned(uci, state, plan) {
	// A shell restore can retire the marker without changing generation.
	if (readGeneration(state) !== plan.generation || readBaseline(state, plan.binding) !== plan.baseline)
		return false;
	const view = inspectUci(uci);
	return !view.error && view.identity === plan.identity && view.previous === plan.target;
}

function compensate(uci, state, plan) {
	if (!stillOwned(uci, state, plan))
		return false;
	const generation = bumpGeneration(state);
	saveReloadIntent(state, { ...plan, generation, previous: plan.target, target: plan.previous });
	const reverted = writeUci(uci, plan.target, plan.previous, plan.identity);
	return reverted.changed === true;
}

function finish(uci, state, action, plan, succeeded, onRetry, retries) {
	if (!succeeded) {
		// A failed uninstall reload leaves the restored mask committed. The
		// marker is the retry record even when there is no more UCI work.
		let rolledBack = false;
		if (action != 'restore' && plan.changed) {
			try {
				rolledBack = withLock(state, () => compensate(uci, state, plan), onRetry, retries) === true;
			} catch (e) {
				// A failed recovery must not turn a reload failure into success.
				rolledBack = false;
			}
		}
		return { error: 'firewall_reload_failed', rolledBack };
	}
	return withLock(state, function() {
		if (!stillOwned(uci, state, plan)) {
			// A newer toggle owns its own baseline. An older uninstall
			// must not claim the marker has been retired.
			if (action == 'restore')
				return { error: 'restore_raced' };
			if (action == 'enable' || plan.baseline === null)
				return { changed: plan.changed };
			return { changed: plan.changed, retained: hasBaseline(state) };
		}
		clearReloadIntent(state, plan.generation);
		// If interrupted here, the existing baseline permits a repeated
		// restore to verify reload before trying to retire it again.
		if (action != 'enable' && plan.baseline !== null) {
			try {
				dropBaseline(state, plan.baseline, plan.binding);
			} catch (e) {
				return { error: 'baseline_cleanup_failed' };
			}
		}
		return { changed: plan.changed };
	}, onRetry, retries);
}

function transact(uci, state, action, reload, onRetry, retries, hooks, expected) {
	assert(index(['enable', 'disable', 'restore'], action) >= 0, 'unknown action');
	try {
		const plan = withLock(state, () => begin(uci, state, action, hooks, expected), onRetry, retries);
		if (!plan.reload)
			return plan;
		// Never hold a UCI cursor or the transaction lock across reload.
		const succeeded = reload() === true;
		if (plan.commitUnverified) {
			// Reload the committed state, but do not roll back or retire a
			// baseline when another writer may own the current value.
			if (!succeeded)
				return { error: 'firewall_reload_failed', rolledBack: false };
			try {
				withLock(state, () => {
					if (readGeneration(state) === plan.generation)
						clearReloadIntent(state, plan.generation);
				}, onRetry, retries);
			} catch (e) {
				// Leave an intent that could not be retired safely.
			}
			return { error: 'firewall_commit_raced' };
		}
		if (!succeeded || action == 'restore')
			return finish(uci, state, action, plan, succeeded, onRetry, retries);
		try {
			const result = finish(uci, state, action, plan, succeeded, onRetry, retries);
			return result.error ? { ...result, changed: plan.changed } : result;
		} catch (e) {
			return { error: 'rollback_tracking_failed', changed: plan.changed };
		}
	} catch (e) {
		return { error: 'state_failed' };
	}
};

export function transactWithState(dir, state, action, reload, onRetry, retries, afterStage, afterCommit) {
	return transact(fixtureUci(dir), state, action, reload, onRetry, retries, { afterStage, afterCommit });
};

export function transactInstalled(action, reload, expected) {
	try {
		const state = installedState();
		return transact(installedUci(), state, action, reload, null, 5, null, expected);
	} catch (e) {
		return { error: 'state_failed' };
	}
};

export function transactFixture(dir, action, reload, onRetry, retries, afterStage, afterCommit) {
	return transactWithState(dir, fixtureState(dir), action, reload, onRetry, retries, afterStage, afterCommit);
};

// The real transaction revalidates the paths and binding under the lock.
export function installedIdentity(expected) {
	try {
		const state = installedState();
		const uci = installedUci(true);
		const marker = hasBaseline(state);
		const zone = observeUci(uci, expected);
		if (zone.error || (marker && readBaseline(state, zone.binding) === null))
			return null;
		return zone.identity;
	} catch (e) {
		return null;
	}
};
