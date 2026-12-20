const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const ctx={console,Intl,Date,URL,URLSearchParams,location:{search:''},crypto:require('crypto').webcrypto,localStorage:{getItem:()=>null},document:{querySelector:()=>({})}};
vm.createContext(ctx);vm.runInContext(code+`\nglobalThis.test={seed,assignments,today,plusDate,home,agenda,casa,taskRow,trashRow,maintenance,scheduled,personColors,houseManager,onboarding,readRpcResponse,signOut,mutation,myPending,setState:s=>{state=s;homeState=s?._snapshots?s._snapshots[0]:s;planCache={};if(s)day=today()},setDay:d=>{day=d},setDemo:b=>{demo=b},getState:()=>state,setSession:s=>{session=s},getSession:()=>session,setAlerts:a=>{alerts=a},setHouseholds:items=>{households=items},setSources:(house,pairs)=>{homeState=house;pairStates=Object.fromEntries(pairs.map(x=>[x.control_id,x]));rebuildUnified();planCache={}}}`,ctx);
const t=ctx.test,s=t.seed(),d=t.today();t.setState(s);const [a,b,c]=s.members.map(x=>x.id);
const task=s.tasks[0];s.tasks=[task];task.starts_on=t.plusDate(d,-6);
function add(date,actual,expected){const assignment=t.assignments(date)[0];assert.equal(assignment.effective,expected);s.completions.push({id:require('crypto').randomUUID(),task_id:task.id,task_title:task.title,occurrence_date:date,original_member_id:assignment.effective,completed_by:actual,exempt:false,completed_at:date+'T12:00:00Z'})}
add(t.plusDate(d,-6),a,a);add(t.plusDate(d,-5),b,b);add(t.plusDate(d,-4),c,c);
assert.equal(t.assignments(t.plusDate(d,-3))[0].effective,a,'All three rotate before repeat');
s.absences.push({id:'absence',member_id:b,starts_on:t.plusDate(d,-3),ends_on:t.plusDate(d,-1)});
add(t.plusDate(d,-3),a,a);add(t.plusDate(d,-2),c,c);add(t.plusDate(d,-1),a,a);
assert.equal(t.assignments(d)[0].effective,b,'Returning resident keeps place without accumulating extra turns');
add(d,a,b);
assert.equal(t.assignments(t.plusDate(d,1))[0].effective,b,'Actual helper moves to back, responsible still takes own turn');

s.absences.push({member_id:a,starts_on:d,ends_on:null},{member_id:b,starts_on:d,ends_on:null},{member_id:c,starts_on:d,ends_on:null});
assert.equal(t.assignments(t.plusDate(d,1))[0].effective,null,'All absent leaves task unassigned');
const balanced=t.seed();t.setState(balanced);const assignments=t.assignments(d),mins=balanced.members.map(m=>assignments.filter(x=>x.effective===m.id).reduce((s,x)=>s+x.duration_minutes,0));assert.ok(Math.max(...mins)-Math.min(...mins)<=30,'Initial ties spread workload');
const colors=balanced.members.map(m=>t.personColors(m.id).ink);assert.equal(new Set(colors).size,balanced.members.length,'Each household member has a distinct color');
const homeHtml=t.home();for(const x of assignments)assert.ok(homeHtml.includes(x.title),'Every task of the day is on the first screen');const firstOther=homeHtml.indexOf('Das outras pessoas'),mineToday=assignments.filter(x=>x.effective===a);assert.ok(mineToday.length&&mineToday.every(x=>homeHtml.indexOf(x.title)<firstOther),'My tasks come before everyone else\'s');assert.ok(!homeHtml.slice(0,homeHtml.indexOf('t-list')).includes('trash-raise'),'Nothing sits above the task list');

const other=assignments.find(x=>x.effective!==a),otherRow=t.taskRow(other,d);assert.ok(otherRow.includes('class="who"')&&otherRow.includes('Eu faço'),'Other people\'s rows show the name and offer to help');
const held=t.seed();held.tasks=[held.tasks[0]];held.tasks[0].starts_on=t.plusDate(d,-1);held.completions=[{id:'held',task_id:held.tasks[0].id,task_title:held.tasks[0].title,occurrence_date:t.plusDate(d,-1),original_member_id:a,completed_by:b,completed_at:t.plusDate(d,-1)+'T12:00:00Z'}];t.setState(held);assert.equal(t.assignments(d)[0].effective,a,'Covered person keeps next turn even if another resident never did the task');
console.log('PASS: full rotation, coverage keeps the next turn, no extra debt, absences, actual helper queue, per-person colors, resident filters and accessible task labels');
// Regression: doing someone else's easy task must not move your own obligations.
const isolated=t.seed();isolated.members=isolated.members.slice(0,2);isolated.tasks=isolated.tasks.slice(0,3).map((task,i)=>({...task,title:['Limpar areia dos gatos','Regar plantas','Limpar banheiro'][i],duration_minutes:10,assignee_id:a}));t.setState(isolated);
const before=t.assignments(d),helper=a,covered=before.find(x=>x.effective===b);assert.equal(before.filter(x=>x.effective===helper).length,2,'Fixture: helper has two tasks');assert.ok(covered,'Fixture: other person has one task');
const nextBefore=t.assignments(t.plusDate(d,1));
isolated.completions.push({id:'isolation-cover',task_id:covered.id,task_title:covered.title,occurrence_date:d,original_member_id:b,completed_by:helper,completed_at:d+'T12:00:00Z'});
for(const date of [d,t.plusDate(d,1)]){const initial=date===d?before:nextBefore,after=t.assignments(date);for(const task of initial.filter(x=>x.id!==covered.id))assert.equal(after.find(x=>x.id===task.id).effective,task.effective,'Covering one task cannot reassign another task, today or tomorrow')}
console.log('PASS: coverage cannot transfer unrelated duties');

const catalog=t.seed();catalog.tasks[0].recurrence='weekly';catalog.tasks[0].starts_on=t.plusDate(d,30);catalog.tasks[1].recurrence='once';catalog.tasks[1].starts_on=t.plusDate(d,60);catalog.tasks[2].active=false;t.setState(catalog);
const html=t.agenda(),onceAt=html.indexOf('Um dia só'),archAt=html.indexOf('<details id="archivedTasks"');assert.ok(html.indexOf(catalog.tasks[0].title)<onceAt&&html.includes('Semanal'),'Recurring tasks listed even when not scheduled today');assert.ok(html.indexOf(catalog.tasks[1].title)>onceAt&&onceAt<archAt,'One-off tasks are separate');assert.ok(html.indexOf(catalog.tasks[2].title)>archAt&&!/<details id="archivedTasks"[^>]*\sopen[\s>]/.test(html),'Archived tasks are collapsed');
console.log('PASS: catalog lists registered recurrences independent of date and separates one-off tasks');

const variable={recurrence:'interval',interval_days:2,starts_on:'2026-01-30'};
assert.equal(t.scheduled(variable,'2026-01-29'),false);assert.equal(t.scheduled(variable,'2026-01-30'),true);assert.equal(t.scheduled(variable,'2026-01-31'),false);assert.equal(t.scheduled(variable,'2026-02-01'),true);variable.interval_days=4;assert.equal(t.scheduled(variable,'2026-02-03'),true);assert.equal(t.scheduled(variable,'2026-02-01'),false);
console.log('PASS: anchored variable recurrence crosses month boundaries without drifting');
const former=t.seed();former.members[1].is_active=false;t.setState(former);assert.ok(!t.casa().includes('Ana'),'Removed residents are not listed');
console.log('PASS: removed residents are not listed');


(async()=>{
 const storage=new Map();ctx.localStorage={getItem:k=>storage.get(k)||null,setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)};vm.runInContext('render=()=>{}',ctx);
 const shared=t.seed(),privateState={household:{...shared.household,name:'Aquário'},scope:'pair',control_id:'private-test',members:shared.members.slice(0,2),tasks:[{...shared.tasks[0],id:'private-task'}],absences:[],completions:[],settlements:[]};
 t.setState(shared);const originalShared=JSON.stringify(shared),before=t.assignments(d);t.setSources(shared,[privateState]);
 assert.equal(t.getState().tasks.length,shared.tasks.length+1,'All authorized tasks are visible together');assert.equal(t.assignments(d).length,shared.tasks.length+1);
 const privateTask=t.assignments(d).find(task=>task.id==='private-task');assert.ok([a,b].includes(privateTask.effective),'Private rotation excludes the third resident');
 assert.equal(t.getState().tasks.find(task=>task.id==='private-task')._control_id,'private-test');
 const tasks=t.assignments(d);for(const task of before)assert.equal(tasks.find(x=>x.id===task.id).effective,task.effective,'Private tasks do not change shared assignments');
 await t.mutation('casa_complete_task',{p_task_id:'private-task'},source=>source.completions.push({id:'private-completion',task_id:'private-task',task_title:'Aquário',occurrence_date:d,original_member_id:b,completed_by:a,completed_at:d+'T12:00:00Z'}));assert.ok(storage.has('casa.demo.control.private-test'));assert.equal(JSON.stringify(shared),originalShared,'Private mutations preserve shared data');assert.equal(t.getState().tasks.length,shared.tasks.length+1,'Combined view remains after private mutation');
 t.setSources(shared,[]);assert.ok(!t.getState().tasks.some(task=>task.id==='private-task'),'A snapshot without authorized controls reveals no private task');
 const calls=[];t.setSources(shared,[privateState]);t.setDemo(false);t.setSession({user:{id:'test-user'}});ctx.rpc=async(name,args)=>{calls.push({name,args});return privateState};await t.mutation('casa_archive_task',{p_task_id:'private-task'},()=>{});assert.equal(calls[0].name,'casa_pair_archive_task');assert.equal(calls[0].args.p_control,'private-test');assert.equal(JSON.stringify(shared),originalShared);
 console.log('PASS: private tasks stay visible and isolated');
 t.setDemo(false);t.setSession({user:{id:'test-user',user_metadata:{}}});t.setHouseholds([{id:'own',name:'Minha casa',owner_id:'test-user',is_current:true,is_default:false},{id:'other',name:'Casa compartilhada',owner_id:'someone-else',is_current:false,is_default:true}]);const manager=t.houseManager();assert.ok(manager.includes('house-switch')&&manager.includes('house-default')&&manager.includes('house-delete')&&manager.includes('house-leave')&&manager.includes('onboard-join'),'House settings support current/default distinction and joining another house');
 const modal={open:false,showModal(){this.open=true},close(){this.open=false}},content={innerHTML:''},form={};ctx.document.querySelector=q=>q==='#modal'?modal:q==='#modalContent'?content:q==='#modal form'?form:{};t.onboarding(true,{name:'Casa do casal',members:[]},'invite');assert.ok(content.innerHTML.includes('Casa do casal')&&content.innerHTML.includes('name="make_default"'),'Joining by invite clearly identifies the target and offers default house');
 assert.ok(content.innerHTML.includes('data-action="logout"'),'Account logout is accessible from onboarding without a house');
 assert.equal(await t.readRpcResponse({ok:true,status:204,text:async()=>''}),null,'Successful void response does not fail JSON parsing');assert.equal(await t.readRpcResponse({ok:true,status:200,text:async()=>'   '}),null);assert.deepEqual(JSON.parse(JSON.stringify(await t.readRpcResponse({ok:true,status:200,text:async()=>'{"saved":true}'}))),{saved:true});await assert.rejects(t.readRpcResponse({ok:false,status:403,text:async()=>'{"message":"Sem acesso"}'}),/Sem acesso/);await assert.rejects(t.readRpcResponse({ok:false,status:502,text:async()=>'<html>Bad gateway</html>'}),/HTTP 502/);
 ctx.navigator={serviceWorker:{getRegistration:()=>new Promise(()=>{})}};vm.runInContext('toast=()=>{}',ctx);t.setSession({user:{id:'test-user'},access_token:'test-token'});storage.set('casa.session','test');t.setState(null);t.signOut();assert.equal(t.getSession(),null,'Logout works without a house and does not wait for the service worker');assert.equal(storage.has('casa.session'),false);assert.equal(modal.open,false,'Logout closes the onboarding modal');
 console.log('PASS: empty RPC responses, no-house logout, and logout');



{
 const source=t.seed();
 const [first, second, third]=source.members;
 const date=t.today();
 const day=new Date(date+'T12:00:00Z').getUTCDay()||7;
 const common={...source.tasks[0],starts_on:date,recurrence:'daily',active:true};
 source.tasks=[
  {...common,id:'afternoon',due_time:'13:30',weekly_schedule:{[day]:first.id}},
  {...common,id:'night',due_time:'22:30',weekly_schedule:{[day]:second.id}}
 ];
 source.absences=[];source.completions=[];
 t.setState(source);
 assert.deepEqual(Array.from(t.assignments(date),task=>task.effective),[first.id,second.id]);
 source.absences.push({member_id:first.id,starts_on:date});
 assert.equal(t.assignments(date)[0].redistributed,true);
 assert.notEqual(t.assignments(date)[0].effective,first.id);
 assert.equal(t.assignments(date)[1].effective,second.id);
 source.completions.push({id:'covered',task_id:'afternoon',occurrence_date:date,original_member_id:first.id,completed_by:third.id,completed_at:date+'T14:00:00Z'});
 assert.equal(t.assignments(date)[0].completion.completed_by,third.id);
 assert.equal(t.assignments(date)[1].effective,second.id);
 console.log('PASS: separate daily time slots, weekday assignments, absence fallback and coverage history');
}

{
 vm.runInContext("globalThis.extra={setRewards:r=>{rewardsState=r},setMaint:m=>{maint=m},darkHex,maintNext,maintOwner,maintDays,everyText,addStep,maintenance,pontos,earnedOf,medalsOf}",ctx);
 const x=ctx.extra,source=t.seed(),date=t.today();
 const [first,second,third]=source.members;
 source.tasks=[{...source.tasks[0],id:'noon',due_time:'12:00',duration_minutes:25,starts_on:t.plusDate(date,-3),recurrence:'daily',active:true,assignee_id:first.id}];
 source.absences=[];source.completions=[];t.setState(source);x.setRewards({rewards:[],redemptions:[],exemptions:[],trash:[]});
 // "Hoje não dá": passa para outra pessoa e a vez volta para quem passou
 const base=[0,1,2,3].map(k=>t.assignments(t.plusDate(date,k))[0].effective),owner=base[0];
 x.setRewards({rewards:[],redemptions:[],trash:[],exemptions:[{member_id:owner,task_id:'noon',day:date,paid:false}]});
 const passed=[0,1].map(k=>t.assignments(t.plusDate(date,k))[0].effective);
 assert.notEqual(passed[0],owner,'Passed task goes to someone else');
 assert.equal(passed[1],owner,'The turn comes back to who passed');
 // Isenção paga: pula a vez sem devolver
 x.setRewards({rewards:[],redemptions:[],trash:[],exemptions:[{member_id:owner,task_id:'noon',day:date,paid:true}]});
 const paid=[0,1,2].map(k=>t.assignments(t.plusDate(date,k))[0].effective);
 assert.notEqual(paid[0],owner);assert.notEqual(paid[1],owner,'Paid exemption does not create a payback turn');
 x.setRewards({rewards:[],redemptions:[],exemptions:[],trash:[]});
 // Manutenções
 assert.equal(x.addStep('2026-01-31','meses',1),'2026-02-28','Monthly step clamps to month end');
 assert.equal(x.everyText({every_n:3,unit:'meses'}),'A cada 3 meses');
 x.setMaint({items:[{id:'m1',title:'Trocar filtro de água',emoji:'💧',every_n:3,unit:'meses',duration_minutes:10,fixed_member_id:second.id,starts_on:t.plusDate(date,-1)},{id:'m2',title:'Escova do robô',emoji:'🤖',every_n:2,unit:'semanas',duration_minutes:10,fixed_member_id:null,starts_on:date}],log:[{id:'l1',maintenance_id:'m2',done_by:first.id,done_on:t.plusDate(date,-20),created_at:new Date(Date.now()-20*864e5).toISOString(),title:'Escova do robô',duration_minutes:10}]});
 const [m1,m2]=[0,1].map(i=>vm.runInContext('maint.items['+i+']',ctx));
 assert.equal(x.maintOwner(m1),second.id,'Fixed person always does it');
 assert.notEqual(x.maintOwner(m2),first.id,'Rotation picks someone who has not done it');
 assert.equal(x.maintNext(m2),t.plusDate(date,-6),'Next due counts from the last time it was done');
 assert.ok(x.maintDays(m2)<0&&x.maintenance().includes('Atrasada há 6 dias'),'Overdue maintenance is flagged');
 assert.ok(!/ pts|[Mm]edalha|Placar/.test(t.home()),'Points stay out of the task list');
 const before=x.earnedOf(first.id);source.completions.push({id:'c1',task_id:'noon',task_title:'Meio-dia',occurrence_date:date,original_member_id:second.id,completed_by:first.id,completed_at:new Date().toISOString()});t.setState(source);
 assert.equal(x.earnedOf(first.id)-before,4,'25 min is worth 3 points, plus 1 for helping');
 vm.runInContext('medalCache={}',ctx);const medals=x.medalsOf(first.id);assert.ok(medals.length>=60&&medals.find(m=>m.name==='Primeira tarefa').ok,'First task medal is earned');
 const page=x.pontos();assert.ok(page.includes('Pontos de cada um')&&page.includes('Isenção')&&!/undefined|NaN/.test(page),'Points page renders');
 source.completions.push({id:'c2',task_id:'p',task_title:'Privada',occurrence_date:date,completed_by:first.id,completed_at:new Date().toISOString(),_control_id:'c'});assert.equal(x.earnedOf(first.id)-before,4,'Private tasks give no points');
 assert.match(x.darkHex('#ffffff'),/^#[0-9a-f]{6}$/);
 console.log('PASS: pass keeps turn, paid exemption skips, points and medals, maintenance with fixed person, rotation and due dates');
}
{
 const source=t.seed(),[first,second]=source.members,date=t.today();t.setDemo(true);t.setState(source);
 const alert=o=>({id:'lx',kind:'lixo_cozinha',reported_by:first.id,assignee_id:second.id,claimed:false,done_at:null,created_at:new Date().toISOString(),...o});
 assert.ok(t.trashRow(alert({})).includes('Não está em casa'),'Anyone can skip somebody who is away');
 assert.ok(!t.trashRow(alert({claimed:true})).includes('Não está em casa'),'A confirmed person is not skipped');
 assert.ok(t.trashRow(alert({assignee_id:first.id})).includes('alert-pass'));
 t.setAlerts([alert({assignee_id:null})]);const html=t.home();
 assert.ok(html.includes('quem chegar primeiro')&&html.indexOf('Lixo da cozinha')<html.indexOf('Limpar a areia'),'An unanswered alert is at the top for everybody');
 t.setDay(t.plusDate(date,1));assert.ok(!t.home().includes('Lixo da cozinha cheio'),'Alerts belong to today only');t.setAlerts([]);
 console.log('PASS: trash alert can skip people who are away');
}
{
 const source=t.seed(),[a,b]=source.members,date=t.today(),D=n=>t.plusDate(date,n),at=n=>D(n)+'T15:00:00Z';
 const wash={...source.tasks[2],id:'wash',title:'Lavar roupas',recurrence:'interval',interval_days:4,starts_on:D(-8)},hang={...source.tasks[2],id:'hang',title:'Estender roupas',recurrence:'after',after_task_id:'wash',after_days:1,starts_on:D(-8)};
 source.tasks=[wash,hang];source.completions=[];
 const has=n=>{t.setState(source);return t.assignments(D(n)).some(x=>x.id==='hang')},done=(id,n)=>({id:id+n,task_id:id,task_title:id,occurrence_date:D(n),original_member_id:a.id,completed_by:a.id,completed_at:at(n)});
 for(let n=-8;n<=20;n++)assert.ok(!has(n),'Never shows before the first task is done');
 source.completions=[done('wash',0)];assert.deepEqual([0,1,2].map(has),[false,true,false],'Shows on the next day only');
 source.completions=[done('wash',-1)];assert.deepEqual([-1,0,1].map(has),[false,true,false]);
 source.completions=[done('wash',-3)];assert.deepEqual([-1,0,1].map(has),[false,true,false],'Stays on today until somebody does it');
 source.completions=[done('wash',-3),done('hang',-1)];assert.deepEqual([-2,-1,0,1].map(has),[false,true,false,false],'Done: waits for the next wash');
 hang.after_days=0;source.completions=[done('wash',0)];assert.deepEqual([0,1].map(has),[true,false],'Same day works');
 hang.after_days=1;t.setState(source);assert.ok(t.agenda().includes('No dia seguinte a “Lavar roupas”'));
 // 22h em São Paulo = 01h UTC do dia seguinte
 const doneAt=(n,h)=>[{...done('wash',n),completed_at:new Date(Date.parse(D(n)+'T03:00:00Z')+h*36e5).toISOString()}],time=n=>{t.setState(source);return t.assignments(D(n)).find(x=>x.id==='hang')?.due_time.slice(0,5)};
 hang.due_time='21:00';hang.after_days=0;source.completions=doneAt(0,22);assert.equal(time(0),'22:00','Same day: never born late');source.completions=doneAt(0,19);assert.equal(time(0),'21:00');
 hang.after_hours=2;source.completions=doneAt(0,22);assert.deepEqual([time(0),time(1)],[undefined,'00:00'],'22h + 2h is midnight of the next day');source.completions=doneAt(0,19);assert.equal(time(0),'21:00');
 hang.after_hours=null;hang.after_days=1;source.completions=doneAt(0,22);assert.equal(time(1),'21:00','Next day keeps the fixed time');
 console.log('PASS: follow-up task only appears after the previous one is done');
}
{
 vm.runInContext("globalThis.who={demoSaveTask,seenBy,controlFor,linkedTasks}",ctx);const w=ctx.who,source=t.seed(),[a,b,c]=source.members.map(m=>m.id),date=t.today();t.setDemo(true);t.setSources(source,[]);
 const find=title=>t.getState().tasks.find(x=>x.title===title),base={emoji:'🧺',assignee_id:a,due_time:'10:00',starts_on:date,duration_minutes:10,active:true};
 w.demoSaveTask({...base,title:'Lavar',recurrence:'daily'},[a,c]);const wash=find('Lavar');assert.deepEqual([...wash._participants].sort(),[a,c].sort(),'Only the chosen residents see it');
 w.demoSaveTask({...base,title:'Estender',recurrence:'after',after_task_id:wash.id,after_days:0},[c,a]);assert.equal(find('Estender')._control_id,wash._control_id,'Same people, same group, in any order');
 assert.ok([0,1,2,3].every(n=>[a,c].includes(t.assignments(t.plusDate(date,n)).find(x=>x.id===wash.id).effective)),'Rotation only includes who sees the task');
 w.demoSaveTask({...wash},[a]);assert.deepEqual([...find('Estender')._participants],[a],'Linked tasks move together');assert.equal(w.seenBy([c,a]),'só você e Pedro');
 w.demoSaveTask({...find('Lavar')},null);assert.equal(find('Lavar')._control_id,null);assert.equal(t.getState().tasks.filter(x=>x.title==='Lavar').length,1,'Moved, not duplicated');
 source.absences.push({id:'x',member_id:a,starts_on:date,ends_on:null});w.demoSaveTask({...base,title:'Dupla',recurrence:'daily'},[a,b]);assert.equal(t.assignments(date).find(x=>x.title==='Dupla').effective,b,'House absences apply to private tasks');
 source.absences=[];const who=(title,n)=>t.assignments(t.plusDate(date,n)).find(x=>x.title===title).effective,days=[0,1,2,3,4];
 w.demoSaveTask({...base,title:'Quarto',recurrence:'daily',doers:[c]},null);assert.ok(days.every(n=>who('Quarto',n)===c),'Only the chosen person does it, everyone sees it');
 w.demoSaveTask({...base,title:'Par',recurrence:'daily',doers:[b,c]},[a,b,c]);assert.deepEqual([...new Set(days.map(n=>who('Par',n)))].sort(),[b,c].sort(),'The creator can stay out of the rotation and still see it');
 t.setState(t.getState());assert.ok(t.home().includes('Quarto')&&t.agenda().includes('quem faz: Pedro'));
 console.log('PASS: who can see a task is any set of residents');
}
})().catch(error=>{console.error(error);process.exitCode=1});
