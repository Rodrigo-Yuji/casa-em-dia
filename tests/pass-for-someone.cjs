// "Hoje não dá" em nome de outra pessoa: só aquela tarefa muda, dá para voltar atrás.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const store={},els={},el=s=>els[s]??={dataset:{},style:{},classList:{add(){},remove(){}},append(){},close(){},showModal(){}};
const ctx={console,Intl,Date,URL,URLSearchParams,setTimeout,clearTimeout,navigator:{},location:{search:'',hash:''},crypto:require('crypto').webcrypto,localStorage:{getItem:k=>store[k]??null,setItem:(k,v)=>{store[k]=v}},document:{querySelector:el,createElement:()=>({}),body:null}};
vm.createContext(ctx);vm.runInContext(code+";render=()=>{planCache={}};toast=m=>{globalThis.said=m};modal=h=>{globalThis.html=h};demo=true;globalThis.t={seed,today,plusDate,assignments,home,taskSheet,action,me,passTask,live:f=>{demo=false;rpc=f},set:s=>{homeState=s;pairStates={};day=today();rewardsState=demoRewards();rebuildUnified();planCache={}}}",ctx);
(async()=>{
const {t}=ctx,date=t.today(),src=t.seed(),base=src.tasks[0];t.set(src);const mine=t.me().id,other=src.members.find(m=>m.id!==mine);
const set=(...o)=>{src.tasks=o.map((x,i)=>({...base,id:'t'+i,weekly_schedule:null,doers:null,assignee_id:other.id,starts_on:date,recurrence:'daily',active:true,...x}));src.completions=[];src.absences=[];t.set(src)};
const who=(id,d=date)=>t.assignments(d).find(x=>x.id===id).effective,btn=(a,d=date)=>({dataset:{id:'t0',date:d,member:a}});
set({},{due_time:'20:00'});const second=who('t1');assert.equal(who('t0'),other.id);
t.taskSheet('t0',date);assert.ok(ctx.html.includes(other.name+' não pode')&&ctx.html.includes(`data-member="${other.id}"`));
await t.action('pass',btn(other.id));assert.notEqual(who('t0'),other.id);assert.equal(who('t1'),second,'Other tasks stay');assert.equal(who('t0',t.plusDate(date,1)),other.id,'The turn comes back');
assert.ok(ctx.said.includes('no lugar de '+other.name));assert.ok(t.home().includes(other.name+' não pode'));
t.taskSheet('t0',date);assert.ok(ctx.html.includes(other.name+' pode</button>'));
await t.action('pass-undo',btn(other.id));assert.equal(who('t0'),other.id);
// Só essa pessoa pode fazer: não há para quem passar. A própria vez continua com "Hoje não dá".
set({doers:[other.id]});t.taskSheet('t0',date);assert.ok(!ctx.html.includes('data-action="pass"'));
set({assignee_id:mine});t.taskSheet('t0',date);assert.ok(ctx.html.includes('Hoje não dá')&&!ctx.html.includes(' não pode</button>'));
let args;t.live(async(n,a)=>{args=a;return{rewards:[],redemptions:[],exemptions:[],trash:[]}});
await t.passTask('t0',date,false,other.id);assert.equal(args.p_member,other.id);await t.passTask('t0',date);assert.ok(!('p_member' in args));
console.log('PASS: passing a task for somebody else, undoing it, and when it is not offered');
})().catch(e=>{console.error(e);process.exit(1)});
