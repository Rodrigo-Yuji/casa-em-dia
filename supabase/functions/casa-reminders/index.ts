import { createClient } from "npm:@supabase/supabase-js@2.95.3";
import webpush from "npm:web-push@3.6.7";

Deno.serve(async (req) => {
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {auth:{persistSession:false,autoRefreshToken:false}});
  const { data: config, error: configError } = await admin.rpc("casa_push_config_service");
  const origin=req.headers.get("origin");
  const allowed = config && origin === new URL(config.site_url).origin;
  const headers: Record<string,string> = {"Content-Type":"application/json","Vary":"Origin"};
  if(allowed) headers["Access-Control-Allow-Origin"]=origin!;
  headers["Access-Control-Allow-Headers"]="authorization,apikey,content-type,x-client-info";
  headers["Access-Control-Allow-Methods"]="POST,OPTIONS";
  if(req.method==="OPTIONS") return new Response(null,{status:allowed?204:403,headers});
  const reply=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers});
  if(configError||!config) return reply({error:"Configuração indisponível."},503);
  if(req.method!=="POST") return reply({error:"Método inválido."},405);
  if(origin&&!allowed) return reply({error:"Origem inválida."},403);
  let body; try{body=await req.json()}catch{return reply({error:"Corpo inválido."},400)}
  const cron=req.headers.get("x-casa-cron")===config.cron_token;
  let userId: string|undefined;
  if(!cron){
    const token=req.headers.get("authorization")?.replace(/^Bearer /i,"");
    if(!token) return reply({error:"Entre na sua conta."},401);
    const {data,error}=await admin.auth.getUser(token);
    if(error||!data.user) return reply({error:"Sessão inválida."},401);
    userId=data.user.id;
    if(body.test!==true) return reply({error:"Acesso restrito."},403);
    if(body.channel==="whatsapp"){
      const {data:c,error:e}=await admin.rpc("casa_whatsapp_test_contact",{p_user:userId});
      if(e) return reply({error:"Não foi possível consultar o WhatsApp."},500);
      if(!c) return reply({error:"Salve seu WhatsApp primeiro ou espere 1 minuto entre testes."},429);
      const text=`✅ *Casa em dia*\nOi, ${c.name}! O WhatsApp está funcionando.\nVocê vai receber o resumo do dia às ${c.morning} e, só se faltar algo, um lembrete às ${c.evening}.`;
      const ok=await sendWhatsApp(c.phone,c.apikey,text);
      return ok?reply({sent:1}):reply({error:"O CallMeBot recusou o envio. Confira o número e a chave."},502);
    }
  }
  webpush.setVapidDetails(config.site_url,config.vapid_public,config.vapid_private);
  const {data:rows,error}=await admin.rpc(cron?"casa_push_due":"casa_push_test_subscriptions",cron?{}:{p_user:userId});
  if(error) return reply({error:"Não foi possível consultar lembretes."},500);
  let sent=0,failed=0;
  for(const item of rows||[]){
    const endpointUrl=new URL(item.endpoint);
    const host=endpointUrl.hostname;
    if(endpointUrl.protocol!=="https:"||!(host==="fcm.googleapis.com"||host==="updates.push.services.mozilla.com"||host.endsWith(".push.apple.com")||host.endsWith(".notify.windows.com"))) {failed++;continue;}
    if(cron){
      const {data:claimed,error:claimError}=await admin.rpc("casa_push_claim",{p_subscription:item.subscription_id,p_task:item.task_id,p_date:item.occurrence_date});
      if(claimError||!claimed) continue;
    }
    const destination=new URL(config.site_url);
    if(cron&&item.household_id)destination.searchParams.set("house",item.household_id);
    if(cron&&item.control_id)destination.searchParams.set("control",item.control_id);
    destination.hash="hoje";
    const payload=JSON.stringify({title:cron?item.emoji+" Hora de cuidar da casa":"Casa em dia • Tudo certo!",body:cron?item.title+" — sua tarefa está te esperando.":"Os lembretes estão funcionando neste aparelho.",tag:cron?item.task_id+"-"+item.occurrence_date:"casa-test",url:destination.href});
    try{
      await webpush.sendNotification({endpoint:item.endpoint,keys:{p256dh:item.p256dh,auth:item.auth}},payload,{TTL:900,urgency:"high",timeout:10000});
      sent++;
      if(cron) await admin.rpc("casa_push_finish",{p_subscription:item.subscription_id,p_task:item.task_id,p_date:item.occurrence_date});
    }catch(e){
      failed++;
      const status=(e as {statusCode?:number}).statusCode;
      if(cron&&(status===410||status===404)) await admin.rpc("casa_push_finish",{p_subscription:item.subscription_id,p_task:item.task_id,p_date:item.occurrence_date,p_expired:true});
      console.error("Push delivery failed",status||"network");
    }
  }
  let wa={sent:0,failed:0}, alerts=0, maintenance=0;
  if(cron){
    try{ alerts=await sendAlertsDue(admin,config.site_url); }
    catch(e){ console.error("Alert batch failed",(e as Error).message); }
    try{ maintenance=await sendMaintenanceDue(admin,config.site_url); }
    catch(e){ console.error("Maintenance batch failed",(e as Error).message); }
    try{ wa=await sendWhatsAppDue(admin,config.site_url); }
    catch(e){ console.error("WhatsApp batch failed",(e as Error).message); }
  }
  return reply({sent,failed,whatsapp:wa,alerts,maintenance});
});

// ---- Aviso "Lixo cheio!": avisa só a pessoa da vez, uma vez (celular + WhatsApp) ----
type AlertItem={alert_id:string;kind:string;household_id:string;house_name:string;member_id:string;name:string;reported_by:string;created_local:string;
  subscriptions:{id:string;endpoint:string;p256dh:string;auth:string}[];whatsapp:{phone:string;apikey:string}|null};
// deno-lint-ignore no-explicit-any
async function sendAlertsDue(admin:any,siteUrl:string){
  const {data,error}=await admin.rpc("casa_alert_due");
  if(error) throw new Error("alert due: "+error.message);
  let n=0;
  for(const a of (data||[]) as AlertItem[]){
    const {data:marked}=await admin.rpc("casa_alert_mark_notified",{p_alert:a.alert_id,p_member:a.member_id});
    if(!marked) continue;
    const link=new URL(siteUrl); link.searchParams.set("house",a.household_id); link.hash="hoje";
    const where=a.kind==="lixo_banheiro"?"do banheiro":"da cozinha";
    const payload=JSON.stringify({title:`🗑️ Lixo ${where} cheio`,body:`É a sua vez de tirar o lixo ${where} (avisado por ${a.reported_by} às ${a.created_local}).`,tag:"alerta-"+a.alert_id,url:link.href});
    for(const s of a.subscriptions||[]){
      try{ await webpush.sendNotification({endpoint:s.endpoint,keys:{p256dh:s.p256dh,auth:s.auth}},payload,{TTL:3600,urgency:"high",timeout:10000}); }
      catch(e){ const st=(e as {statusCode?:number}).statusCode; if(st===410||st===404) await admin.from("casa_push_subscriptions").delete().eq("id",s.id); console.error("Alert push failed",st||"network"); }
    }
    if(a.whatsapp){
      await sendWhatsApp(a.whatsapp.phone,a.whatsapp.apikey,`🗑️ *Lixo ${where} cheio!*\n${a.name}, é a sua vez de tirar o lixo ${where} (avisado por ${a.reported_by} às ${a.created_local}).\n\nQuando tirar, marque no app: ${link.href}`);
      await new Promise(r=>setTimeout(r,1500));
    }
    n++;
  }
  return n;
}

// ---- Manutenções: avisa o responsável uma vez quando vence ----
type MaintItem={maintenance_id:string;due_on:string;kind?:string;buy_item?:string;next_due?:string;title:string;emoji:string;household_id:string;member_id:string;
  subscriptions:{id:string;endpoint:string;p256dh:string;auth:string}[]};
// deno-lint-ignore no-explicit-any
async function sendMaintenanceDue(admin:any,siteUrl:string){
  const {data,error}=await admin.rpc("casa_maintenance_due");
  if(error) throw new Error("maintenance due: "+error.message);
  let n=0;
  for(const m of (data||[]) as MaintItem[]){
    const {data:marked}=await admin.rpc("casa_maintenance_mark_notified",{p_item:m.maintenance_id,p_due:m.due_on,p_member:m.member_id,p_kind:m.kind||"due"});
    if(!marked) continue;
    const link=new URL(siteUrl); link.searchParams.set("house",m.household_id); link.hash="manutencoes";
    const buy=m.kind==="buy", when=(m.next_due||m.due_on).split("-").reverse().slice(0,2).join("/");
    const payload=JSON.stringify(buy
      ?{title:`🛒 Comprar: ${m.buy_item}`,body:`Para ${m.title} em ${when}. Quando comprar, marque no app.`,tag:"buy-"+m.maintenance_id+"-"+m.due_on,url:link.href}
      :{title:`${m.emoji||"🔧"} Manutenção na sua vez`,body:`${m.title}: chegou a hora. Quando fizer, marque no app.`,tag:"manut-"+m.maintenance_id+"-"+m.due_on,url:link.href});
    for(const s of m.subscriptions||[]){
      try{ await webpush.sendNotification({endpoint:s.endpoint,keys:{p256dh:s.p256dh,auth:s.auth}},payload,{TTL:43200,urgency:"normal",timeout:10000}); }
      catch(e){ const st=(e as {statusCode?:number}).statusCode; if(st===410||st===404) await admin.from("casa_push_subscriptions").delete().eq("id",s.id); console.error("Maintenance push failed",st||"network"); }
    }
    n++;
  }
  return n;
}

// ---- WhatsApp (CallMeBot): resumo da manhã e lembrete da noite, no máximo 2 por pessoa/dia ----
async function sendWhatsApp(phone:string,apikey:string,text:string):Promise<boolean>{
  const url=new URL("https://api.callmebot.com/whatsapp.php");
  url.searchParams.set("phone",phone);
  url.searchParams.set("text",text);
  url.searchParams.set("apikey",apikey);
  try{
    const r=await fetch(url,{signal:AbortSignal.timeout(15000)});
    const body=(await r.text()).slice(0,400);
    if(!r.ok||/(error|invalid|incorrect|not (valid|allowed|activated)|wrong|blocked)/i.test(body)){
      console.error("CallMeBot refused",r.status,body.replace(/\d{6,}/g,"#"));
      return false;
    }
    return true;
  }catch(e){
    console.error("CallMeBot network",(e as Error).name);
    return false;
  }
}
type WaTask={title:string;emoji:string;due_time:string};
type WaItem={member_id:string;kind:"manha"|"noite";day:string;phone:string;apikey:string;name:string;household_id:string;house_name:string;tasks:WaTask[]};
function waMessage(item:WaItem,siteUrl:string):string{
  const link=new URL(siteUrl); link.searchParams.set("house",item.household_id); link.hash="hoje";
  const list=item.tasks.slice(0,12).map(t=>`• ${t.emoji||"✔️"} ${t.title} (${t.due_time})`).join("\n");
  const more=item.tasks.length>12?`\n…e mais ${item.tasks.length-12}`:"";
  const n=item.tasks.length;
  if(item.kind==="manha")
    return `☀️ *Bom dia, ${item.name}!*\nHoje você tem ${n} ${n===1?"tarefa":"tarefas"} em ${item.house_name}:\n${list}${more}\n\nMarcar como feito: ${link.href}`;
  return `⏰ *${item.name}, ${n===1?"ficou 1 tarefa":`ficaram ${n} tarefas`} de hoje:*\n${list}${more}\n\nSe já fez, marque no app: ${link.href}`;
}
// deno-lint-ignore no-explicit-any
async function sendWhatsAppDue(admin:any,siteUrl:string){
  const {data,error}=await admin.rpc("casa_whatsapp_due");
  if(error) throw new Error("due: "+error.message);
  let sent=0,failed=0;
  for(const item of (data||[]) as WaItem[]){
    const {data:claimed,error:claimError}=await admin.rpc("casa_whatsapp_claim",{p_member:item.member_id,p_kind:item.kind,p_day:item.day});
    if(claimError||!claimed) continue;
    if(await sendWhatsApp(item.phone,item.apikey,waMessage(item,siteUrl))){
      sent++;
      await admin.rpc("casa_whatsapp_finish",{p_member:item.member_id,p_kind:item.kind,p_day:item.day});
    } else failed++;
    await new Promise(r=>setTimeout(r,1500)); // espaçar envios ao CallMeBot
  }
  return {sent,failed};
}
