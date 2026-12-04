import {test} from "node:test";
import assert from "node:assert/strict";
import {buildManualServiceSegments,assignedScheduleDuration} from "../src/lib/manual-appointment-selection.ts";
import {isSimultaneousSchedule} from "../src/components/agenda/joint-service-presentation.ts";
const base="2030-01-01T14:00:00Z";
const services=[{id:"a",duration_min:90},{id:"b",duration_min:45},{id:"c",duration_min:20}];
const assignments=(staffIds,mode)=>staffIds.map((staffId,i)=>({staffId,serviceId:services[i].id,...(mode?{scheduleMode:mode}:{})}));
const hours=lines=>lines.map(line=>[line.startsAt.slice(11,16),line.endsAt.slice(11,16)]);
test("three distinct professionals work in parallel with ordinary durations",()=>{
 const lines=buildManualServiceSegments(services,assignments(["A","B","C"],"simultaneous"),base);
 assert.deepEqual(hours(lines),[["14:00","15:30"],["14:00","14:45"],["14:00","14:20"]]);
 assert.equal(assignedScheduleDuration(lines,"simultaneous"),90);
});
test("same professional has sequential lane; other professional starts together",()=>{
 const lines=buildManualServiceSegments(services,assignments(["A","A","C"],"simultaneous"),base);
 assert.deepEqual(hours(lines),[["14:00","15:30"],["15:30","16:15"],["14:00","14:20"]]);
 assert.equal(assignedScheduleDuration(lines,"simultaneous"),135);
});
test("same professional all services, no incompatible overlap",()=>{
 const lines=buildManualServiceSegments(services,assignments(["A","A","A"],"simultaneous"),base);
 assert.equal(assignedScheduleDuration(lines,"simultaneous"),155);
 assert.deepEqual(hours(lines),[["14:00","15:30"],["15:30","16:15"],["16:15","16:35"]]);
});
test("legacy and explicit sequential preserve chronological service intervals",()=>{
 for(const mode of [undefined,"sequential"]){
  const lines=buildManualServiceSegments(services,assignments(["A","B","C"],mode),base);
  assert.deepEqual(hours(lines),[["14:00","15:30"],["15:30","16:15"],["16:15","16:35"]]);
  assert.equal(assignedScheduleDuration(lines,"sequential"),155);
 }
});
test("same professional explicit duration override is honored and only affects its lane",()=>{
 const chosen=assignments(["A","B","A"],"simultaneous");chosen[0].durationMin=30;
 const lines=buildManualServiceSegments(services,chosen,base);
 assert.deepEqual(hours(lines),[["14:00","14:30"],["14:00","14:45"],["14:30","14:50"]]);
 assert.equal(assignedScheduleDuration(lines,"simultaneous"),50);
});
test("invalid mixed mode is not silently accepted",()=>{
 const a=assignments(["A","B","C"],"simultaneous");delete a[1].scheduleMode;
 assert.deepEqual(buildManualServiceSegments(services,a,base),[]);
});
test("agenda labels explicit modes and historical overlap, not just number of staff",()=>{
 const convert=lines=>lines.map(l=>({starts_at:l.startsAt,ends_at:l.endsAt,staff:{id:l.staffId,name:l.staffId}}));
 const sequential=convert(buildManualServiceSegments(services,assignments(["A","B","C"]),base));
 const concurrent=convert(buildManualServiceSegments(services,assignments(["A","B","C"],"simultaneous"),base));
 assert.equal(isSimultaneousSchedule(sequential),false);
 assert.equal(isSimultaneousSchedule(concurrent),true);
 assert.equal(isSimultaneousSchedule(concurrent,"simultaneous"),true);
 assert.equal(isSimultaneousSchedule(sequential,"sequential"),false);
});
