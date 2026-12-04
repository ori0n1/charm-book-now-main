import assert from 'node:assert/strict';
import test from 'node:test';
import {layoutProfessionalAppointments,getTimelineVisualPeriods,groupContiguousTimelineServices} from '../src/components/agenda/professional-timeline-utils.ts';
const a=(id,start,end,extras={})=>({id,staffId:'staff',startsAt:`2026-12-05T${start}:00Z`,endsAt:`2026-12-05T${end}:00Z`,status:'confirmed',clientName:'Cliente sintético Nome Completo',serviceName:'Serviço sintético Nome Completo',professionalName:'Profissional QA',durationLabel:'10 min',privateDetails:true,...extras});
test('10m and immediately adjacent45m use the same full-width lane, exact scaled height',()=>{
 const result=layoutProfessionalAppointments([a('short','09:00','09:10'),a('next','09:10','09:55')],8,72,'UTC');
 assert.equal(result[0].height,12);assert.equal(result[1].height,54);
 assert.equal(result[0].top+result[0].height,result[1].top);
 assert.deepEqual(result.map(x=>[x.lane,x.laneCount]),[[0,1],[0,1]]);
});
test('75m followed exactly by another75m remains full-width, exact end',()=>{
 const result=layoutProfessionalAppointments([a('first','09:00','10:15'),a('next','10:15','11:30')],8,72,'UTC');
 assert.deepEqual(result.map(x=>x.height),[90,90]);assert.equal(result[0].top+result[0].height,result[1].top);assert.deepEqual(result.map(x=>x.laneCount),[1,1]);
});
test('genuine overlap still gets distinct lanes but adjacent entries do not',()=>{
 const result=layoutProfessionalAppointments([a('first','09:00','09:10'),a('overlap','09:05','09:15'),a('next','09:15','09:55')],8,72,'UTC');
 assert.deepEqual(result.map(x=>[x.lane,x.laneCount]),[[0,2],[1,2],[0,1]]);
});
test('free visual shading resumes immediately after a 10m service, not at quarter-hour',()=>{
 const result=getTimelineVisualPeriods('staff',[{staffId:'staff',startMinutes:540,endMinutes:600}],[a('short','09:00','09:10')],'UTC','2026-12-05');
 assert.deepEqual(result,[{startMinutes:550,endMinutes:600,kind:'free'}]);
});
test('zero-duration marker does not remove real availability',()=>{
 const result=getTimelineVisualPeriods('staff',[{staffId:'staff',startMinutes:540,endMinutes:600}],[a('zero','09:00','09:00')],'UTC','2026-12-05');
 assert.deepEqual(result,[{startMinutes:540,endMinutes:600,kind:'free'}]);
});
test('cancelled and different staff do not change visible free shading',()=>{
 const result=getTimelineVisualPeriods('staff',[{staffId:'staff',startMinutes:540,endMinutes:600}],[a('cancel','09:00','09:30',{status:'cancelled'}),a('other','09:00','09:45',{staffId:'other'})],'UTC','2026-12-05');
 assert.deepEqual(result,[{startMinutes:540,endMinutes:600,kind:'free'}]);
});

test('zero duration marker never narrows a real occupied lane',()=>{
 const result=layoutProfessionalAppointments([a('real','09:00','09:30'),a('instant','09:10','09:10')],8,72,'UTC');
 assert.equal(result.find(x=>x.id==='real').laneCount,1);
 assert.equal(result.find(x=>x.id==='instant').height,1);
});

test('same joint reservation and staff contiguous services become one 55m visual card',()=>{
 const first=a('r:color','09:00','09:10',{sourceId:'r',jointBooking:true,serviceName:'Coloração'});
 const second=a('r:cut','09:10','09:55',{sourceId:'r',jointBooking:true,serviceName:'Corte',durationLabel:'45 min'});
 const grouped=groupContiguousTimelineServices([second,first]);
 assert.equal(grouped.length,1);assert.equal(grouped[0].durationLabel,'55 min');
 assert.deepEqual(grouped[0].groupedServices,[first,second]);
 assert.equal(layoutProfessionalAppointments(grouped,8,72,'UTC')[0].height,66);
});
test('different reservation, staff, status or gap remain separate',()=>{
 const first=a('r:1','09:00','09:10',{sourceId:'r',jointBooking:true});
 for(const second of [a('other:2','09:10','09:55',{sourceId:'other',jointBooking:true}),a('r:2','09:10','09:55',{sourceId:'r',jointBooking:true,staffId:'other'}),a('r:2','09:11','09:55',{sourceId:'r',jointBooking:true}),a('r:2','09:10','09:55',{sourceId:'r',jointBooking:true,status:'completed'})]){
 assert.equal(groupContiguousTimelineServices([first,second]).length,2);
 }
});
test('group preserves union for overlapping same-reservation lines and does not sum duration',()=>{
 const first=a('r:1','09:00','09:30',{sourceId:'r',jointBooking:true});
 const second=a('r:2','09:15','09:45',{sourceId:'r',jointBooking:true});
 const result=groupContiguousTimelineServices([first,second]);
 assert.equal(result.length,1);assert.equal(result[0].durationLabel,'45 min');assert.equal(result[0].groupedServices.length,2);
});
test('sequential, blocked, different privacy, cancelled, unassigned and reminder mismatch do not group',()=>{
 const first=a('r:1','09:00','09:10',{sourceId:'r',jointBooking:true});
 for(const extra of [{jointBooking:false},{kind:'block'},{privateDetails:false},{status:'cancelled'},{manualWhatsAppPending:true}]){
 const second=a('r:2','09:10','09:55',{sourceId:'r',jointBooking:true,...extra});
 assert.equal(groupContiguousTimelineServices([first,second]).length,2);
 }
 assert.equal(groupContiguousTimelineServices([{...first,staffId:'unassigned'},a('r:2','09:10','09:55',{sourceId:'r',jointBooking:true,staffId:'unassigned'})]).length,2);
});
