// O app Android conversa com o site por CasaApp; aqui o aparelho é falso.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const store={},calls=[],dlg={open:false,close(){this.open=false}};let native='';
const sub=n=>({endpoint:'https://fcm.googleapis.com/fcm/send/'+n,keys:{p256dh:'p'.repeat(87),auth:'a'.repeat(22)}});
const CasaApp={pushGet:()=>native,pushEnable:key=>{calls.push(['enable',key]);setTimeout(()=>ctx.answer(),0)},pushDisable:()=>{calls.push(['disable']);native=''},copy:t=>calls.push(['copy',t]),bars:d=>calls.push(['bars',d])};
const ctx={console,Intl,Date,URL,URLSearchParams,setTimeout,clearTimeout,CasaApp,navigator:{},scrollTo(){},location:{search:'',hash:''},crypto:require('crypto').webcrypto,localStorage:{getItem:k=>store[k]??null,setItem:(k,v)=>{store[k]=v}},document:{querySelector:s=>s==='#modal'?dlg:{}}};
vm.createContext(ctx);vm.runInContext(code+`\nrender=()=>{};toast=m=>calls.push(['toast',m]);rpc=async(n,a)=>{calls.push([n,a]);return n==='casa_push_public_key'?'CHAVE':null};demo=false;session={user:{id:'u'},access_token:'t'};state=seed();homeState=state;globalThis.t={enableNotifications,renewAppPush,pushSubscription,action,casa,view:v=>{if(v)currentView=v;return currentView}}`.replace(/calls/g,'__calls'),Object.assign(ctx,{__calls:calls}));
(async()=>{
 ctx.answer=()=>{native=JSON.stringify(sub('um'));ctx.casaPush(sub('um'))};await ctx.t.enableNotifications();
 assert.deepEqual(calls.map(c=>c[0]),['casa_push_public_key','enable','casa_subscribe_push','toast']);assert.equal(calls[1][1],'CHAVE');assert.equal(calls[2][1].p_subscription.endpoint,sub('um').endpoint);
 calls.length=0;await ctx.t.renewAppPush();assert.equal(calls.length,0,'Same address is not sent again');
 native=JSON.stringify(sub('dois'));await ctx.t.renewAppPush();assert.equal(calls[0][1].p_subscription.endpoint,sub('dois').endpoint,'A new address reaches the server');
 calls.length=0;await ctx.t.action('disable-notifications',{dataset:{}});assert.deepEqual(calls.map(c=>c[0]),['casa_unsubscribe_push','disable','toast']);assert.equal(calls[0][1].p_endpoint,sub('dois').endpoint);
 ctx.answer=()=>ctx.casaPush(null,'Permissão negada');await assert.rejects(ctx.t.enableNotifications(),/Permissão negada/);
 ctx.t.view('casa');dlg.open=true;assert.equal(ctx.casaBack(),true);assert.equal(dlg.open,false,'Back closes the window first');assert.equal(ctx.t.view(),'casa');assert.equal(ctx.casaBack(),true);assert.equal(ctx.t.view(),'hoje');assert.equal(ctx.casaBack(),false,'Back on Hoje leaves the app');
 assert.ok(!ctx.t.casa().includes('data-action="install"'),'No install button inside the app');
 console.log('PASS: Android app bridge subscribes, renews, disables, reports refusals and handles back');
})().catch(e=>{console.error(e);process.exit(1)});
