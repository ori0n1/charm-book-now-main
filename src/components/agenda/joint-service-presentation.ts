import { formatStudioTime, getStudioDateKey } from "../../lib/studio-time.ts";

export type JointAgendaServiceLine = {
  id?: string | null;
  starts_at?: string | null;
  ends_at?: string | null;
  staff?: { id: string; name: string } | null;
  services?: { name: string } | null;
};

export function hasJointProfessionals(lines: JointAgendaServiceLine[]) {
  return new Set(lines.map((line) => line.staff?.id).filter(Boolean)).size > 1;
}

/** Explicit new mode is authoritative. Historical records without a mode are
 * labelled simultaneous only when different professionals actually overlap. */
export function isSimultaneousSchedule(lines:readonly JointAgendaServiceLine[],
  mode?: "sequential"|"simultaneous"|null):boolean {
  if(mode==="sequential") return false;
  if(mode==="simultaneous") return hasJointProfessionals([...lines]);
  for (let i=0;i<lines.length;i++) for(let j=i+1;j<lines.length;j++) {
    const a=lines[i],b=lines[j];
    if (a.staff?.id && b.staff?.id && a.staff.id!==b.staff.id &&
      Date.parse(a.starts_at??"")<Date.parse(b.ends_at??"") &&
      Date.parse(b.starts_at??"")<Date.parse(a.ends_at??"")) return true;
  }
  return false;
}

export function visibleServiceLinesForAgenda<T extends JointAgendaServiceLine>(
  lines: T[],
  dateKey: string,
  staffId: string,
  timeZone?: string | null,
) {
  return lines.filter(
    (line) =>
      Boolean(line.starts_at) &&
      getStudioDateKey(line.starts_at!, timeZone) === dateKey &&
      (staffId === "all" || line.staff?.id === staffId),
  );
}

export function describeJointColleagues(
  lines: JointAgendaServiceLine[],
  ownLine: JointAgendaServiceLine,
  timeZone?: string | null,
) {
  return lines
    .filter((line) => line !== ownLine && line.staff?.id !== ownLine.staff?.id)
    .map((line) =>
      `${line.staff?.name ?? "Profissional"}: ${line.services?.name ?? "Serviço"}, ${formatStudioTime(line.starts_at!, timeZone)}–${formatStudioTime(line.ends_at!, timeZone)}`,
    )
    .join("; ");
}
