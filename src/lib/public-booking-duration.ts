// The booking RPC accepts unique service IDs; quote rows must match this
// contract exactly. Never use a catalog duration when the quote is missing.
export type BookingDurationLine = { service_id: string; duration_min: number };
export type BookingDurationAssignment = { serviceId: string; staffId: string };

export function getEffectiveBookingDurations(
  serviceIds: readonly string[],
  lines: readonly BookingDurationLine[],
  expectedTotal?: number,
) {
  if (!serviceIds.length || new Set(serviceIds).size !== serviceIds.length ||
      lines.length !== serviceIds.length) return null;
  const result = new Map<string, number>();
  const expected = new Set(serviceIds);
  for (const line of lines) {
    if (!expected.has(line.service_id) || result.has(line.service_id) ||
        !Number.isInteger(line.duration_min) || line.duration_min < 0) return null;
    result.set(line.service_id, line.duration_min);
  }
  if (expectedTotal != null && [...result.values()].reduce((total, value) => total + value, 0) !== expectedTotal) return null;
  return result.size === expected.size ? result : null;
}

export function getJointQuotedStaffDurations(
  assignments: readonly BookingDurationAssignment[],
  durations: ReadonlyMap<string, number> | null,
) {
  if (!durations || !assignments.length ||
      new Set(assignments.map((line) => line.serviceId)).size !== assignments.length ||
      assignments.length !== durations.size) return [];
  const totals = new Map<string, number>();
  for (const line of assignments) {
    const duration = durations.get(line.serviceId);
    if (!line.staffId || duration == null) return [];
    totals.set(line.staffId, (totals.get(line.staffId) ?? 0) + duration);
  }
  return [...totals].map(([staffId, durationMin]) => ({ staffId, durationMin }));
}

export function getBookingDurationSignature(
  serviceIds: readonly string[],
  durations: ReadonlyMap<string, number>,
  staffDurations: readonly { staffId: string; durationMin: number }[],
) {
  return JSON.stringify([
    serviceIds.map((id) => [id, durations.get(id)]),
    [...staffDurations].sort((a,b) => a.staffId.localeCompare(b.staffId)),
  ]);
}
