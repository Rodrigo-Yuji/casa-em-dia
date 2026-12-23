// Dias seguidos pulam dias sem tarefa; tarefa vinculada conta do dia da anterior, mesmo marcada depois.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const ctx={console,Intl,Date,URL,URLSearchParams,setTimeout,clearTimeout,navigator:{},location:{search:'',hash:''},crypto:require('crypto').webcrypto,localStorage:{getItem:()=>null,setItem(){}},document:{querySelector:()=>({})}};
vm.createContext(ctx);vm.runInContext(code+';globalThis.t={seed,today,plusDate,assignments,memberStats,set:s=>{state=s;homeState=s;planCache={};medalCache={}}}',ctx);
const {t}=ctx,date=t.today(),D=n=>t.plusDate(date,n),src=t.seed();src.members=src.members.slice(0,2);src.absences=[];const [a,b]=src.members,base=src.tasks[2];
const done=(id,n,who=a,at=D(n)+'T15:00:00Z')=>({id:id+n,task_id:id,task_title:id,occurrence_date:D(n),original_member_id:who.id,completed_by:who.id,completed_at:at});
const task=o=>({...base,weekly_schedule:null,doers:[a.id],assignee_id:a.id,starts_on:D(-30),created_at:D(-30)+'T12:00:00Z',...o});
const streak=(who=a)=>{t.set(src);return t.memberStats(who.id).streak};
// Tarefa a cada 2 dias: os dias vazios não quebram nem somam.
src.tasks=[task({id:'x',recurrence:'interval',interval_days:2})];src.completions=[done('x',-6),done('x',-4),done('x',-2)];assert.equal(streak(),3,'Empty days are skipped, not counted');
src.completions=[done('x',-6),done('x',-2)];assert.equal(streak(),1,'A day with an undone task breaks it');
src.tasks=[task({id:'x',recurrence:'daily'})];src.completions=[done('x',-3),done('x',-2),done('x',-1)];assert.equal(streak(),3);
src.completions=[done('x',-4),done('x',-1)];assert.equal(streak(),1);
src.absences=[{id:'v',member_id:a.id,starts_on:D(-3),ends_on:D(-2)}];assert.equal(streak(),2,'Travel days are skipped');src.absences=[];
src.tasks=[task({id:'x',recurrence:'interval',interval_days:2}),task({id:'new',recurrence:'daily',created_at:D(0)+'T12:00:00Z'})];src.completions=[done('x',-4),done('x',-2)];assert.equal(streak(),2,'A task created later does not break past days');
assert.equal(streak(b),0);
// Marcada hoje, na data de ontem: a vinculada de 1 dia é hoje.
src.tasks=[task({id:'wash',recurrence:'daily'}),task({id:'hang',recurrence:'after',after_task_id:'wash',after_days:1})];
const has=n=>{t.set(src);return t.assignments(D(n)).some(x=>x.id==='hang')},days=()=>[-1,0,1].map(has).join();
src.completions=[done('wash',-1,a,D(0)+'T05:00:00Z')];assert.equal(days(),'false,true,false','Backdated: counts from the task day');
src.completions=[done('wash',0,a,D(0)+'T05:00:00Z')];assert.equal(days(),'false,false,true','Done on its day');
console.log('PASS: streak skips days without tasks; backdated completion keeps the follow-up date');
