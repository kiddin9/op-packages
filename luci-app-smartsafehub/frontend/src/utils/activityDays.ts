// SPDX-License-Identifier: GPL-3.0-or-later
import type { ActivityEvent } from '../types/activity';

export function activityDays(events: ActivityEvent[]) {
  const days = new Map<string, ActivityEvent[]>();
  for (const event of events) {
    const date = new Date(event.occurredAt * 1000);
    const key = `${date.getFullYear()}-${date.getMonth() + 1}-${date.getDate()}`;
    const group = days.get(key);
    if (group) group.push(event);
    else days.set(key, [event]);
  }
  return Array.from(days, ([key, items]) => ({ key, items }));
}
