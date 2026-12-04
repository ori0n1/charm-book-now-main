export type ManualAppointmentStaffServiceLink = {
  staff_id: string;
  service_id: string;
};

export type ManualServiceAssignment = {
  serviceId: string;
  staffId: string;
  durationMin?: number;
  scheduleMode?: "sequential" | "simultaneous";
};

export type ManualServiceSegment = ManualServiceAssignment & {
  startsAt: string;
  endsAt: string;
  durationMin: number;
};

export function tenantScopedStaffServiceLinks(
  links: readonly ManualAppointmentStaffServiceLink[],
  staffIds: Iterable<string>,
  serviceIds: Iterable<string>,
) {
  const allowedStaffIds = new Set(staffIds);
  const allowedServiceIds = new Set(serviceIds);
  return links.filter(
    (link) => allowedStaffIds.has(link.staff_id) && allowedServiceIds.has(link.service_id),
  );
}

export function manualAppointmentServicesForStaff<T extends { id: string }>(
  services: readonly T[],
  links: readonly ManualAppointmentStaffServiceLink[],
  staffId: string,
) {
  if (!staffId) return [];
  const serviceIds = new Set(
    links.filter((link) => link.staff_id === staffId).map((link) => link.service_id),
  );
  return services.filter((service) => serviceIds.has(service.id));
}

export function isManualAppointmentServiceAllowed(
  links: readonly ManualAppointmentStaffServiceLink[],
  staffId: string,
  serviceId: string,
) {
  return links.some((link) => link.staff_id === staffId && link.service_id === serviceId);
}

export function manualAppointmentStaffForService<T extends { id: string }>(
  staff: readonly T[],
  links: readonly ManualAppointmentStaffServiceLink[],
  serviceId: string,
) {
  const staffIds = new Set(
    links.filter((link) => link.service_id === serviceId).map((link) => link.staff_id),
  );
  return staff.filter((person) => staffIds.has(person.id));
}

export function filterAndSortManualAppointmentServices<T extends { name: string }>(
  services: readonly T[],
  query: string,
) {
  const normalizedQuery = normalizeManualServiceSearch(query.trim());
  return services
    .filter(
      (service) =>
        !normalizedQuery || normalizeManualServiceSearch(service.name).includes(normalizedQuery),
    )
    .slice()
    .sort((first, second) =>
      first.name.localeCompare(second.name, "pt-PT", { sensitivity: "base" }),
    );
}

function normalizeManualServiceSearch(value: string) {
  return value
    .toLocaleLowerCase("pt-PT")
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "");
}

/** Distinct professionals start concurrently. Services on one professional
 * remain sequential in the selected order; no artificial duration reductions. */
export function assignedScheduleDuration(
  lines: readonly {staffId:string;durationMin:number}[],mode:"sequential"|"simultaneous",
): number {
  if (mode==="sequential") return lines.reduce((total,line)=>total+line.durationMin,0);
  const totals=new Map<string,number>();
  for(const line of lines) totals.set(line.staffId,(totals.get(line.staffId)??0)+line.durationMin);
  return Math.max(0,...totals.values());
}

export function buildManualServiceSegments<T extends { id: string; duration_min: number }>(
  services: readonly T[],
  assignments: readonly ManualServiceAssignment[],
  startsAt: string,
): ManualServiceSegment[] {
  const servicesById = new Map(services.map((service) => [service.id, service]));
  const base = new Date(startsAt).getTime();
  let cursor = base;
  if (!Number.isFinite(cursor)) return [];
  const simultaneous = assignments.some((line)=>line.scheduleMode==="simultaneous");
  if (simultaneous && assignments.some((line)=>line.scheduleMode!=="simultaneous")) return [];
  const staffCursors = new Map<string,number>();

  return assignments.flatMap((assignment) => {
    const service = servicesById.get(assignment.serviceId);
    if (!service || !assignment.staffId || service.duration_min <= 0) return [];
    const durationMin = assignment.durationMin ?? service.duration_min;
    if (!Number.isInteger(durationMin) || durationMin < 5 || durationMin > service.duration_min) return [];
    if (simultaneous) cursor=staffCursors.get(assignment.staffId)??base;
    const segmentStartsAt = new Date(cursor).toISOString();
    cursor += durationMin * 60_000;
    if (simultaneous) staffCursors.set(assignment.staffId,cursor);
    return [
      {
        ...assignment,
        startsAt: segmentStartsAt,
        endsAt: new Date(cursor).toISOString(),
        durationMin,
      },
    ];
  });
}
