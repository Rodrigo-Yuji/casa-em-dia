// Tarefa adiável: muda o dia de uma vez só; a vez continua com quem adiou; subsequentes também.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const store={},els={},el=s=>els[s]??={dataset:{},style:{},classList:{add(){},remove(){}},append(){},close(){},showModal(){}};
const ctx={console,Intl,Date,URL,URLSearchParams,setTimeout,clearTimeout,navigator:{},location:{search:'',hash:''},crypto:require('crypto').webcrypto,localStorage:{getItem:k=>store[k]??null,setItem:(k,v)=>{store[k]=v}},document:{querySelector:el,createElement:()=>({}),body:null}};
vm.createContext(ctx);vm.runInContext(code+";render=()=>{planCache={}};toast=()=>{};modal=h=>{globalThis.html=h};bindForm=f=>{globalThis.submit=f};demo=true;globalThis.t={seed,today,plusDate,assignments,home,agenda,taskSheet,postponeModal,action,moves:()=>state.postponements,set:s=>{homeState=s;pairStates={};day=today();rewardsState=demoRewards();rebuildUnified();planCache={}}}",ctx);
(async()=>{
const {t}=ctx,date=t.today(),D=n=>t.plusDate(date,n),src=t.seed();src.members=src.members.slice(0,2);const [a,b]=src.members,base=src.tasks[2];
const task=o=>({...base,title:'Lavar',weekly_schedule:null,doers:null,assignee_id:a.id,starts_on:D(0),recurrence:'interval',interval_days:3,postponable:true,...o}),plan=(...tasks)=>{src.tasks=tasks;src.completions=[];src.postponements=[];t.set(src)};
const on=(id,ns=[0,1,2,3,4])=>ns.filter(n=>t.assignments(D(n)).some(x=>x.id===id)).join(),who=(id,n)=>t.assignments(D(n)).find(x=>x.id===id)?.effective,form=v=>({get:()=>v});
plan(task({id:'x'}));assert.equal(on('x'),'0,3');assert.ok(t.home().includes('data-action="postpone"'));
t.postponeModal('x',date);assert.ok(ctx.html.includes('A próxima pela repetição continua em'));await ctx.submit(form(D(2)));
assert.equal(on('x'),'2,3','Only this occurrence moves');assert.equal(who('x',2),a.id);assert.ok(t.agenda().includes('adiada para'));
t.taskSheet('x',D(2));assert.ok(ctx.html.includes('Trocar o dia')&&ctx.html.includes('Não adiar'));
t.postponeModal('x',D(2));await ctx.submit(form(D(1)));assert.equal(on('x'),'1,3','Changing the day edits the same postponement');assert.equal(t.moves().length,1);
await t.action('postpone-undo',{dataset:{id:'x',date}});assert.equal(on('x'),'0,3');
// Diária: no dia escolhido aparece uma vez só. Sem a opção, não há botão.
plan(task({id:'x',recurrence:'daily'}));t.postponeModal('x',date);await ctx.submit(form(D(1)));assert.equal(on('x'),'1,2,3,4');assert.equal(t.assignments(D(1)).length,1);
plan(task({id:'x',postponable:false}));assert.ok(!t.home().includes('data-action="postpone"'));
// A vez continua com quem adiou, mesmo com outra pessoa na preferência.
plan(task({id:'x',starts_on:D(-5),interval_days:30}));src.postponements=[{task_id:'x',member_id:b.id,from_day:D(-5),to_day:date}];t.set(src);assert.equal(who('x',0),b.id);assert.ok(!t.home().includes('data-action="postpone"'),'Only the person of the turn');
src.absences=[{id:'v',member_id:b.id,starts_on:date,ends_on:date}];t.set(src);assert.equal(who('x',0),a.id,'Away: goes to somebody else');src.absences=[];
// Subsequente atrasada: some de hoje, volta no dia escolhido.
plan(task({id:'w',starts_on:D(-9),interval_days:60}),task({id:'x',starts_on:D(-9),recurrence:'after',after_task_id:'w',after_days:0,doers:[a.id]}));
const done=(id,n)=>({id:id+n,task_id:id,task_title:id,occurrence_date:D(n),original_member_id:a.id,completed_by:a.id,completed_at:D(n)+'T15:00:00Z'});
src.completions=[done('w',-2)];t.set(src);assert.equal(on('x'),'0');t.postponeModal('x',date);await ctx.submit(form(D(2)));assert.equal(on('x'),'2');
src.postponements=[{task_id:'x',member_id:a.id,from_day:D(-2),to_day:D(-1)}];t.set(src);assert.equal(on('x'),'0','Not done on the new day: stays on today');
src.completions.push(done('x',0));t.set(src);assert.equal(t.assignments(D(1)).length,0);
console.log('PASS: postponing moves one occurrence, keeps the turn, edits, undoes and works for follow-ups');
})().catch(e=>{console.error(e);process.exit(1)});
