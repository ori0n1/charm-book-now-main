import assert from "node:assert/strict";
import test from "node:test";
import {
  getEffectiveBookingDurations,
  getJointQuotedStaffDurations,
  getBookingDurationSignature,
} from "../src/lib/public-booking-duration.ts";

const effective = (lines, ids = lines.map(([id]) => id), total = lines.reduce((sum, [,min]) => sum + min,0)) =>
  getEffectiveBookingDurations(ids, lines.map(([service_id,duration_min]) => ({service_id,duration_min})), total);
const assigned = (pairs) => pairs.map(([serviceId,staffId]) => ({serviceId,staffId}));
const lanes = (pairs,durations) => getJointQuotedStaffDurations(assigned(pairs),durations);

test("normal service duration 120 remains 120; configured offer returns 10", () => {
  assert.equal(effective([["color",120]]).get("color"),120);
  assert.equal(effective([["color",10]]).get("color"),10);
});

test("quote lines map by unique service ID even when returned in a different order", () => {
  const durations = effective([["cut",45],["color",10],["nails",75]],["nails","color","cut"]);
  assert.deepEqual(lanes([["nails","A"],["color","B"],["cut","B"]],durations),[
    {staffId:"A",durationMin:75},{staffId:"B",durationMin:55},
  ]);
  assert.equal(Math.max(...lanes([["nails","A"],["color","B"],["cut","B"]],durations).map(x=>x.durationMin)),75);
});

test("same professional 75+10+45 uses 130 sequential minutes", () => {
  const durations = effective([["nails",75],["color",10],["cut",45]]);
  assert.deepEqual(lanes([["nails","A"],["color","A"],["cut","A"]],durations),[{staffId:"A",durationMin:130}]);
});

test("90/45/20 ordinary durations remain parallel across three professionals", () => {
  const durations = effective([["a",90],["b",45],["c",20]]);
  assert.deepEqual(lanes([["a","A"],["b","B"],["c","C"]],durations),[
    {staffId:"A",durationMin:90},{staffId:"B",durationMin:45},{staffId:"C",durationMin:20},
  ]);
});

test("missing, extra, duplicate, invalid or inconsistent quote rows fail closed", () => {
  assert.equal(effective([["color",10]],["color","cut"]),null);
  assert.equal(effective([["color",10],["cut",45]],["color"]),null);
  assert.equal(effective([["color",10],["color",10]],["color","color"]),null);
  assert.equal(effective([["color",10],["color",10]],["color","cut"]),null);
  assert.equal(effective([["color",-1]]),null);
  assert.equal(effective([["color",1.5]]),null);
  assert.equal(effective([["color",10]],["color"],120),null);
});

test("unmapped duplicate or incomplete assignment is rejected, no catalog fallback", () => {
  const durations = effective([["a",10],["b",45]]);
  assert.deepEqual(lanes([["a","A"],["a","B"]],durations),[]);
  assert.deepEqual(lanes([["a","A"]],durations),[]);
  assert.deepEqual(lanes([["a","A"],["b","B"]],null),[]);
});

test("configured zero-duration extra is not inflated", () => {
  const durations = effective([["a",75],["b",0]]);
  assert.deepEqual(lanes([["a","A"],["b","A"]],durations),[{staffId:"A",durationMin:75}]);
});

test("changing duration or staff lane changes selected-slot signature", () => {
 const ids = ["a","b"];
 const pairs = [["a","A"],["b","B"]];
 const old = effective([["a",120],["b",45]]);
 const next = effective([["a",10],["b",45]]);
 assert.notEqual(getBookingDurationSignature(ids,old,lanes(pairs,old)),getBookingDurationSignature(ids,next,lanes(pairs,next)));
 assert.notEqual(getBookingDurationSignature(ids,next,lanes(pairs,next)),getBookingDurationSignature(ids,next,lanes([["a","B"],["b","A"]],next)));
 assert.equal(getBookingDurationSignature(ids,next,lanes(pairs,next)),getBookingDurationSignature(ids,next,[...lanes(pairs,next)].reverse()));
});
