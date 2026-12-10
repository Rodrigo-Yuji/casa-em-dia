const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const ctx={console,Intl,Date,URL,URLSearchParams,location:{search:''},crypto:require('crypto').webcrypto,localStorage:{getItem:()=>null},document:{querySelector:()=>({})}};
vm.createContext(ctx);vm.runInContext(code+`\nglobalThis.test={seed,assignments,taskCard,today,plusDate,setState:s=>{state=s;day=today()},setDemo:b=>{demo=b},personColors,personFilters,pontos,home,agenda,recurrenceText,scheduled,switchControl,mutation,getState:()=>state,setSession:s=>{session=s},visibilityLabel,controlsPanel,people,catalogCard,houseManager,onboarding,readRpcResponse,taskInstructions,signOut,updateHeaderAccount,openMenu,closeMenu,getSession:()=>session,setHouseholds:items=>{households=items},setSources:(house,pairs)=>{homeState=house;pairStates=Object.fromEntries(pairs.map(x=>[x.control_id,x]));pairControls=pairs.map(x=>({id:x.control_id,name:x.household.name}));rebuildUnified()},setCatalog:(kind,status='all')=>{catalogTab=kind;catalogStatus=status}}`,ctx);
const t=ctx.test,s=t.seed(),d=t.today();t.setState(s);const [a,b,c]=s.members.map(x=>x.id);
const task=s.tasks[0];s.tasks=[task];task.starts_on=t.plusDate(d,-6);
function add(date,actual,expected){const assignment=t.assignments(date)[0];assert.equal(assignment.effective,expected);s.completions.push({id:require('crypto').randomUUID(),task_id:task.id,task_title:task.title,occurrence_date:date,original_member_id:assignment.effective,completed_by:actual,exempt:false,completed_at:date+'T12:00:00Z'})}
add(t.plusDate(d,-6),a,a);add(t.plusDate(d,-5),b,b);add(t.plusDate(d,-4),c,c);
assert.equal(t.assignments(t.plusDate(d,-3))[0].effective,a,'All three rotate before repeat');
s.absences.push({id:'absence',member_id:b,starts_on:t.plusDate(d,-3),ends_on:t.plusDate(d,-1)});
add(t.plusDate(d,-3),a,a);add(t.plusDate(d,-2),c,c);add(t.plusDate(d,-1),a,a);
assert.equal(t.assignments(d)[0].effective,b,'Returning resident keeps place without accumulating extra turns');
add(d,a,b);assert.ok(!t.pontos().includes('Favores a retribuir'),'Coverage is displayed as history rather than a debt ledger');
assert.equal(t.assignments(t.plusDate(d,1))[0].effective,b,'Actual helper moves to back, responsible still takes own turn');
assert.ok(t.pontos().includes('Histórico de cuidados')&&t.pontos().includes(' cobriu '),'History shows who covered whom');
s.absences.push({member_id:a,starts_on:d,ends_on:null},{member_id:b,starts_on:d,ends_on:null},{member_id:c,starts_on:d,ends_on:null});
assert.equal(t.assignments(t.plusDate(d,1))[0].effective,null,'All absent leaves task unassigned');
const balanced=t.seed();t.setState(balanced);const assignments=t.assignments(d),mins=balanced.members.map(m=>assignments.filter(x=>x.effective===m.id).reduce((s,x)=>s+x.duration_minutes,0));assert.ok(Math.max(...mins)-Math.min(...mins)<=30,'Initial ties spread workload');
const colors=balanced.members.map(m=>t.personColors(m.id).ink);assert.equal(new Set(colors).size,balanced.members.length,'Each household member has a distinct color');
assert.ok(t.home().includes('Casa toda'),'Day view offers the whole-house list');
const filters=t.personFilters(assignments);for(const m of balanced.members)assert.ok(filters.includes(m.name),'Every resident has a filter');
const card=t.taskCard(assignments[0],d);assert.ok(card.includes('chip person')&&card.includes('--p-ink'),'Cards use names and color together');
const held=t.seed();held.tasks=[held.tasks[0]];held.tasks[0].starts_on=t.plusDate(d,-1);held.completions=[{id:'held',task_id:held.tasks[0].id,task_title:held.tasks[0].title,occurrence_date:t.plusDate(d,-1),original_member_id:a,completed_by:b,completed_at:t.plusDate(d,-1)+'T12:00:00Z'}];t.setState(held);assert.equal(t.assignments(d)[0].effective,a,'Covered person keeps next turn even if another resident never did the task');
console.log('PASS: full rotation, coverage keeps the next turn, no extra debt, absences, actual helper queue, per-person colors, resident filters and accessible task labels');
// Regression: doing someone else's easy task must not move your own obligations.
const isolated=t.seed();isolated.members=isolated.members.slice(0,2);isolated.tasks=isolated.tasks.slice(0,3).map((task,i)=>({...task,title:['Limpar areia dos gatos','Regar plantas','Limpar banheiro'][i],duration_minutes:10,assignee_id:a}));t.setState(isolated);
const before=t.assignments(d),helper=a,covered=before.find(x=>x.effective===b);assert.equal(before.filter(x=>x.effective===helper).length,2,'Fixture: helper has two tasks');assert.ok(covered,'Fixture: other person has one task');
const nextBefore=t.assignments(t.plusDate(d,1));
isolated.completions.push({id:'isolation-cover',task_id:covered.id,task_title:covered.title,occurrence_date:d,original_member_id:b,completed_by:helper,completed_at:d+'T12:00:00Z'});
for(const date of [d,t.plusDate(d,1)]){const initial=date===d?before:nextBefore,after=t.assignments(date);for(const task of initial.filter(x=>x.id!==covered.id))assert.equal(after.find(x=>x.id===task.id).effective,task.effective,'Covering one task cannot reassign another task, today or tomorrow')}
console.log('PASS: coverage cannot transfer unrelated duties');

const catalog=t.seed();catalog.tasks[0].recurrence='weekly';catalog.tasks[0].starts_on=t.plusDate(d,30);catalog.tasks[1].recurrence='once';catalog.tasks[1].starts_on=t.plusDate(d,60);catalog.tasks[2].active=false;t.setState(catalog);t.setCatalog('recurring');
let html=t.agenda();assert.ok(html.includes(catalog.tasks[0].title)&&html.includes('Semanal'),'Catalog includes recurring tasks even when not scheduled today');assert.ok(html.includes(catalog.tasks[2].title)&&html.includes('Arquivada'),'Catalog includes archived registrations');assert.ok(!html.includes(catalog.tasks[1].title),'One-off task is separate');t.setCatalog('once');html=t.agenda();assert.ok(html.includes(catalog.tasks[1].title)&&!html.includes(catalog.tasks[0].title),'One-off tab shows its own registered tasks');
console.log('PASS: catalog lists registered recurrences independent of date and separates one-off tasks');

const variable={recurrence:'interval',interval_days:2,starts_on:'2026-01-30'};
assert.equal(t.scheduled(variable,'2026-01-29'),false);assert.equal(t.scheduled(variable,'2026-01-30'),true);assert.equal(t.scheduled(variable,'2026-01-31'),false);assert.equal(t.scheduled(variable,'2026-02-01'),true);variable.interval_days=4;assert.equal(t.scheduled(variable,'2026-02-03'),true);assert.equal(t.scheduled(variable,'2026-02-01'),false);
console.log('PASS: anchored variable recurrence crosses month boundaries without drifting');
const former=t.seed();former.members[1].is_active=false;former.completions=[{id:'former-history',task_id:former.tasks[0].id,task_title:'Cuidado antigo',occurrence_date:d,original_member_id:b,completed_by:b,completed_at:d+'T12:00:00Z'}];t.setState(former);const historyMarkup=t.pontos(),historyStart=historyMarkup.indexOf('Histórico de cuidados');assert.ok(!historyMarkup.slice(0,historyStart).includes('Ana'),'Removed residents are absent from participation summary');assert.ok(historyMarkup.slice(historyStart).includes('Ana'),'Historical authors remain identified');
console.log('PASS: removed residents are excluded from current participation while historical authors remain');


(async()=>{
 const storage=new Map();ctx.localStorage={getItem:k=>storage.get(k)||null,setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)};vm.runInContext('render=()=>{}',ctx);
 const shared=t.seed(),privateState={household:{...shared.household,name:'Aquário'},scope:'pair',control_id:'private-test',members:shared.members.slice(0,2),tasks:[{...shared.tasks[0],id:'private-task'}],absences:[],completions:[],settlements:[]};
 t.setState(shared);const originalShared=JSON.stringify(shared),before=t.assignments(d);t.setSources(shared,[privateState]);
 assert.equal(t.getState().tasks.length,shared.tasks.length+1,'All authorized tasks are visible together');assert.equal(t.assignments(d).length,shared.tasks.length+1);
 const privateTask=t.assignments(d).find(task=>task.id==='private-task');assert.ok([a,b].includes(privateTask.effective),'Private rotation excludes the third resident');assert.ok(t.visibilityLabel(privateTask).includes('Ana')&&!t.visibilityLabel(privateTask).includes('Pedro'),'Private label names the other participant');
 assert.equal(t.getState().tasks.find(task=>task.id==='private-task')._control_id,'private-test');
 const tasks=t.assignments(d);for(const task of before)assert.equal(tasks.find(x=>x.id===task.id).effective,task.effective,'Private tasks do not change shared assignments');
 await t.mutation('casa_complete_task',{p_task_id:'private-task'},source=>source.completions.push({id:'private-completion',task_id:'private-task',task_title:'Aquário',occurrence_date:d,original_member_id:b,completed_by:a,completed_at:d+'T12:00:00Z'}));assert.ok(storage.has('casa.demo.control.private-test'));assert.equal(JSON.stringify(shared),originalShared,'Private mutations preserve shared data');assert.equal(t.getState().tasks.length,shared.tasks.length+1,'Combined view remains after private mutation');
 t.setSources(shared,[]);assert.ok(!t.getState().tasks.some(task=>task.id==='private-task'),'A snapshot without authorized controls reveals no private task');
 const calls=[];t.setSources(shared,[privateState]);t.setDemo(false);t.setSession({user:{id:'test-user'}});ctx.rpc=async(name,args)=>{calls.push({name,args});return privateState};await t.mutation('casa_archive_task',{p_task_id:'private-task'},()=>{});assert.equal(calls[0].name,'casa_pair_archive_task');assert.equal(calls[0].args.p_control,'private-test');assert.equal(JSON.stringify(shared),originalShared);
 t.setDemo(true);const solo={...privateState,control_id:'personal',members:[shared.members[0]],household:{...privateState.household,name:'Pessoal'}};shared.tasks[0].active=false;shared.tasks[0].title='Arquivada da casa, sem duplicatas';t.setSources(shared,[solo]);assert.equal(t.visibilityLabel({_control_id:'personal',_participants:[a]}),'🔒 Privada — só você');
 const people=t.people();assert.ok(people.indexOf('Controles privados')<people.indexOf('Convide quem mora com você'),'Control management is before invitations');assert.ok(t.controlsPanel().includes('Renomear')&&t.controlsPanel().includes('Excluir controle'));
 t.setCatalog('recurring');const catalog=t.agenda(),archiveStart=catalog.indexOf('<details id="archivedTasks"');assert.ok(archiveStart>0&&!catalog.slice(0,archiveStart).includes(shared.tasks[0].title),'Archived task is outside active cards');assert.ok(catalog.slice(archiveStart).includes(shared.tasks[0].title));assert.ok(!/<details id="archivedTasks"[^>]*\sopen[\s>]/.test(catalog),'Archive starts collapsed');assert.ok(t.catalogCard(t.getState().tasks[0]).includes('data-action="delete-task"'));
 console.log('PASS: unified visibility, isolated mutations, personal labels, control management placement, collapsed archive and task delete actions');
 t.setDemo(false);t.setSession({user:{id:'test-user',user_metadata:{}}});t.setHouseholds([{id:'own',name:'Minha casa',owner_id:'test-user',is_current:true,is_default:false},{id:'other',name:'Casa compartilhada',owner_id:'someone-else',is_current:false,is_default:true}]);const manager=t.houseManager();assert.ok(manager.includes('house-switch')&&manager.includes('house-default')&&manager.includes('house-delete')&&manager.includes('house-leave')&&manager.includes('onboard-join'),'House settings support current/default distinction and joining another house');
 const modal={open:false,showModal(){this.open=true},close(){this.open=false}},drawer={open:false,showModal(){this.open=true},close(){this.open=false}},toggle={attributes:{},setAttribute(k,v){this.attributes[k]=v}},authButton={textContent:'',dataset:{}},drawerAccount={textContent:''},mobileHouse={textContent:''},content={innerHTML:''},form={};ctx.document.querySelector=q=>q==='#modal'?modal:q==='#modalContent'?content:q==='#modal form'?form:q==='#sideMenu'?drawer:q==='#menuToggle'?toggle:q==='#headerAuth'?authButton:q==='#drawerAccount'?drawerAccount:q==='#mobileHouseName'?mobileHouse:{};t.onboarding(true,{name:'Casa do casal',members:[]},'invite');assert.ok(content.innerHTML.includes('Casa do casal')&&content.innerHTML.includes('name="make_default"'),'Joining by invite clearly identifies the target and offers default house');
 assert.ok(content.innerHTML.includes('data-action="logout"'),'Account logout is accessible from onboarding without a house');
 assert.equal(await t.readRpcResponse({ok:true,status:204,text:async()=>''}),null,'Successful void response does not fail JSON parsing');assert.equal(await t.readRpcResponse({ok:true,status:200,text:async()=>'   '}),null);assert.deepEqual(JSON.parse(JSON.stringify(await t.readRpcResponse({ok:true,status:200,text:async()=>'{"saved":true}'}))),{saved:true});await assert.rejects(t.readRpcResponse({ok:false,status:403,text:async()=>'{"message":"Sem acesso"}'}),/Sem acesso/);await assert.rejects(t.readRpcResponse({ok:false,status:502,text:async()=>'<html>Bad gateway</html>'}),/HTTP 502/);
 ctx.navigator={serviceWorker:{getRegistration:()=>new Promise(()=>{})}};vm.runInContext('toast=()=>{}',ctx);t.setSession({user:{id:'test-user'},access_token:'test-token'});storage.set('casa.session','test');t.setState(null);t.signOut();assert.equal(t.getSession(),null,'Logout works without a house and does not wait for the service worker');assert.equal(storage.has('casa.session'),false);assert.equal(modal.open,false,'Logout closes the onboarding modal');
 t.updateHeaderAccount();assert.equal(authButton.textContent,'Fazer login');assert.equal(authButton.dataset.action,'auth');t.setSession({user:{id:'test-user',email:'test@example.invalid'}});t.setState(null);t.updateHeaderAccount();assert.equal(authButton.textContent,'Sair da conta');assert.equal(authButton.dataset.action,'logout');t.openMenu();assert.equal(drawer.open,true);assert.equal(toggle.attributes['aria-expanded'],'true');t.closeMenu();assert.equal(drawer.open,false);assert.equal(toggle.attributes['aria-expanded'],'false');
 console.log('PASS: empty RPC responses, no-house logout, header login state and sidebar menu toggling');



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
 vm.runInContext("globalThis.extra={setRewards:r=>{rewardsState=r},setMaint:m=>{maint=m},taskPoints,levelOf,badgesOf,medalsOf,darkHex,earnedOf,balanceOf,maintNext,maintOwner,maintDays,everyText,addStep,maintenance,MEDALS}",ctx);
 const x=ctx.extra,source=t.seed(),date=t.today();
 const [first,second,third]=source.members;
 source.tasks=[{...source.tasks[0],id:'noon',due_time:'12:00',duration_minutes:25,starts_on:t.plusDate(date,-3),recurrence:'daily',active:true,assignee_id:first.id}];
 source.absences=[];source.completions=[];t.setState(source);x.setRewards({rewards:[],redemptions:[],exemptions:[],trash:[]});
 assert.equal(x.taskPoints(25),3);assert.equal(x.taskPoints(2),1);assert.equal(x.taskPoints(300),10);
 assert.equal(x.levelOf(120).name,'Organizado(a)');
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
 source.completions.push({id:'c1',task_id:'noon',task_title:'Limpar banheiro',occurrence_date:date,original_member_id:second.id,completed_by:first.id,completed_at:date+'T12:00:00Z'});
 x.setRewards({rewards:[{id:'r',name:'Filme',cost:3}],redemptions:[{id:'z',member_id:first.id,reward_name:'Filme',cost:3,created_at:new Date().toISOString()}],exemptions:[],trash:[]});
 assert.equal(x.earnedOf(first.id),4,'Task points plus one for covering');
 assert.equal(x.balanceOf(first.id),1,'Redemptions are spent from the balance');
 const html=t.pontos();
 assert.ok(html.includes('Pontos de cada um')&&html.includes('Isenção de uma tarefa')&&html.includes('Dia de folga')&&html.includes('Suas medalhas'),'Points page: people points, use points and medals');
 assert.ok(!/Placar|Prêmio do mês|R\$/.test(html),'No scoreboard and no money prize');
 assert.ok(x.MEDALS.length>=60,'At least 60 medals');
 const got=x.medalsOf(first.id).filter(m=>m.ok).map(m=>m.name);
 assert.ok(got.includes('Primeira tarefa')&&got.includes('Mão amiga')===false,'Medals reflect history');
 // Manutenções
 assert.equal(x.addStep('2026-01-31','meses',1),'2026-02-28','Monthly step clamps to month end');
 assert.equal(x.everyText({every_n:3,unit:'meses'}),'A cada 3 meses');
 x.setMaint({items:[{id:'m1',title:'Trocar filtro de água',emoji:'💧',every_n:3,unit:'meses',duration_minutes:10,fixed_member_id:second.id,starts_on:t.plusDate(date,-1)},{id:'m2',title:'Escova do robô',emoji:'🤖',every_n:2,unit:'semanas',duration_minutes:10,fixed_member_id:null,starts_on:date}],log:[{id:'l1',maintenance_id:'m2',done_by:first.id,done_on:t.plusDate(date,-20),created_at:new Date(Date.now()-20*864e5).toISOString(),title:'Escova do robô',duration_minutes:10}]});
 const [m1,m2]=[0,1].map(i=>vm.runInContext('maint.items['+i+']',ctx));
 assert.equal(x.maintOwner(m1),second.id,'Fixed person always does it');
 assert.notEqual(x.maintOwner(m2),first.id,'Rotation picks someone who has not done it');
 assert.equal(x.maintNext(m2),t.plusDate(date,-6),'Next due counts from the last time it was done');
 assert.ok(x.maintDays(m2)<0&&x.maintenance().includes('Atrasada há 6 dias'),'Overdue maintenance is flagged');
 assert.equal(x.earnedOf(first.id),4,'Maintenance gives no points');
 assert.match(x.darkHex('#ffffff'),/^#[0-9a-f]{6}$/);
 console.log('PASS: pass keeps turn, paid exemption skips, points page without money, 60+ medals, maintenance with fixed person, rotation and due dates');
}
})().catch(error=>{console.error(error);process.exitCode=1});
