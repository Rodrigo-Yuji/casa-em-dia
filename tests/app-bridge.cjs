// O app Android conversa com o site por CasaApp; aqui o aparelho é falso.
const fs=require('fs'),vm=require('vm'),assert=require('node:assert/strict');
const code=fs.readFileSync(__dirname+'/../app.js','utf8').split("document.addEventListener('click',async")[0];
const store={},calls=[],dlg={open:false,close(){this.open=false}};let native='';
const sub=n=>({endpoint:'https://fcm.googleapis.com/fcm/send/'+n,keys:{p256dh:'p'.repeat(87),auth:'a'.repeat(22)}});
const CasaApp={pushGet:()=>native,pushEnable:key=>{calls.push(['enable',key]);setTimeout(()=>ctx.answer(),0)},pushDisable:()=>{calls.push(['disable']);native=''},copy:t=>calls.push(['copy',t]),bars:d=>calls.push(['bars',d])};
let latest={version:4,name:'2.1',url:'https://github.com/Rodrigo-Yuji/casa-em-dia/releases/latest/download/Casa-em-dia.apk'};
const ctx={fetch:async u=>{calls.push(['fetch',u]);return{json:async()=>latest}},console,Intl,Date,URL,URLSearchParams,setTimeout,clearTimeout,CasaApp,navigator:{},scrollTo(){},location:{search:'',hash:''},crypto:require('crypto').webcrypto,localStorage:{getItem:k=>store[k]??null,setItem:(k,v)=>{store[k]=v}},document:{querySelector:s=>s==='#modal'?dlg:{}}};
vm.createContext(ctx);vm.runInContext(code+`\nrender=()=>{};toast=m=>calls.push(['toast',m]);rpc=async(n,a)=>{calls.push([n,a]);return n==='casa_push_public_key'?'CHAVE':null};demo=false;session={user:{id:'u'},access_token:'t'};state=seed();homeState=state;globalThis.t={checkAppUpdate,quietSendAt,me,update:()=>appUpdate,enableNotifications,renewAppPush,pushSubscription,action,casa,view:v=>{if(v)currentView=v;return currentView}}`.replace(/calls/g,'__calls'),Object.assign(ctx,{__calls:calls}));
(async()=>{
 ctx.answer=()=>{native=JSON.stringify(sub('um'));ctx.casaPush(sub('um'))};await ctx.t.enableNotifications();
 assert.deepEqual(calls.map(c=>c[0]),['casa_push_public_key','enable','casa_subscribe_push','toast']);assert.equal(calls[1][1],'CHAVE');assert.equal(calls[2][1].p_subscription.endpoint,sub('um').endpoint);
 calls.length=0;await ctx.t.renewAppPush();assert.equal(calls.length,0,'Same address is not sent again');
 native=JSON.stringify(sub('dois'));await ctx.t.renewAppPush();assert.equal(calls[0][1].p_subscription.endpoint,sub('dois').endpoint,'A new address reaches the server');
 calls.length=0;await ctx.t.action('disable-notifications',{dataset:{}});assert.deepEqual(calls.map(c=>c[0]),['casa_unsubscribe_push','disable','toast']);assert.equal(calls[0][1].p_endpoint,sub('dois').endpoint);
 ctx.answer=()=>ctx.casaPush(null,'Permissão negada');await assert.rejects(ctx.t.enableNotifications(),/Permissão negada/);
 ctx.t.view('casa');dlg.open=true;assert.equal(ctx.casaBack(),true);assert.equal(dlg.open,false,'Back closes the window first');assert.equal(ctx.t.view(),'casa');assert.equal(ctx.casaBack(),true);assert.equal(ctx.t.view(),'hoje');assert.equal(ctx.casaBack(),false,'Back on Hoje leaves the app');
 assert.ok(!ctx.t.casa().includes('data-action="install"'),'No install button inside the app');
 // Aviso de atualização: o 2.0 não tem version() e conta como versão 3.
 calls.length=0;await ctx.t.checkAppUpdate();assert.equal(ctx.t.update()?.name,'2.1');assert.ok(ctx.t.casa().includes('Baixar versão 2.1'));assert.equal(calls.filter(c=>c[0]==='toast').length,1,'Told once');
 calls.length=0;await ctx.t.checkAppUpdate();assert.equal(calls.filter(c=>c[0]==='toast').length,0,'Not told twice');
 latest={...latest,url:'https://evil.example/x.apk',version:9};vm.runInContext('appUpdate=null',ctx);await ctx.t.checkAppUpdate();assert.equal(ctx.t.update(),null,'Only GitHub releases of this repo');
 latest={...latest,url:'https://github.com/Rodrigo-Yuji/casa-em-dia/releases/latest/download/Casa-em-dia.apk',version:4};CasaApp.version=()=>4;await ctx.t.checkAppUpdate();assert.equal(ctx.t.update(),null,'Up to date app shows nothing');assert.ok(!ctx.t.casa().includes('Baixar versão'));
 // Horário de silêncio: igual a casa_private.quiet_send_at.
 const m={quiet_start:'23:00:00',quiet_end:'08:00:00'},q=x=>JSON.stringify(ctx.t.quietSendAt(m,x));
 assert.equal(q('03:00'),'{"day":0,"time":"08:00"}');assert.equal(q('23:30'),'{"day":1,"time":"08:00"}');assert.equal(q('12:00'),'{"day":0,"time":"12:00"}');assert.equal(q('08:00'),'{"day":0,"time":"08:00"}');
 assert.equal(JSON.stringify(ctx.t.quietSendAt({quiet_start:'13:00',quiet_end:'15:00'},'14:00')),'{"day":0,"time":"15:00"}');
 assert.equal(JSON.stringify(ctx.t.quietSendAt({quiet_start:null,quiet_end:null},'03:00')),'{"day":0,"time":"03:00"}');
 assert.ok(ctx.t.casa().includes('Silêncio das 23:00 às 08:00'),'Default quiet hours are shown');
 console.log('PASS: app update notice and quiet hours');
 console.log('PASS: Android app bridge subscribes, renews, disables, reports refusals and handles back');
})().catch(e=>{console.error(e);process.exit(1)});
