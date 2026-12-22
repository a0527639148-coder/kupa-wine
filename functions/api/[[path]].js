// Supabase key is server-only; expose only explicitly listed app operations.
const resources = new Set(['sales','customers','products','sale_prices','orders','order_items','subsidies','cash_movements','stock_movements','order_balances','supplier_report','cash_summary','stock_summary','settlement']);
const mutable = new Set(['customers','products','sale_prices','orders','order_items','subsidies','cash_movements','stock_movements']);
const editable = new Set(['customers','products','sale_prices','orders','order_items']);
const rpcs = new Set(['open_sale','import_orders','pay_full','deliver_full','create_order','close_sale']);
const cookie = (name, value, age) => name+'='+encodeURIComponent(value)+'; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age='+age;
const json = (value,status=200,headers={}) => new Response(JSON.stringify(value),{status,headers:{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store',...headers}});
const readCookie=(req,name)=>{const part=req.headers.get('Cookie')?.split('; ').find(v=>v.startsWith(name+'='));return part?decodeURIComponent(part.slice(name.length+1)):null};
export async function onRequest({request,env,params}) {
  const url=new URL(request.url), path=Array.isArray(params.path)?params.path:[params.path], method=request.method;
  if(!env.SUPABASE_URL||!env.SUPABASE_PUBLISHABLE_KEY) return json({error:'חיבור מסד הנתונים טרם הוגדר'},503);
  if(method!=='GET'&&request.headers.get('Origin')!==url.origin) return json({error:'בקשה לא מורשית'},403);
  const upstream=async(route, options={},token=null)=>{
    const headers={'apikey':env.SUPABASE_PUBLISHABLE_KEY,'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{}),...options.headers};
    const res=await fetch(env.SUPABASE_URL.replace(/\/$/,'')+route,{...options,headers});
    let data;try{data=await res.json()}catch{data=null}return {res,data};
  };
  try{
    if(path[0]==='login'&&method==='POST'){
      const {username,email,password,code}=await request.json();
      const name=typeof username==='string'?username.trim():email;
      if(typeof name!=='string'||typeof password!=='string')return json({error:'פרטי כניסה חסרים'},400);
      const legacy=name.includes('@');
      const {res,data}=await upstream(legacy?'/auth/v1/token?grant_type=password':'/functions/v1/kupa-login?app=wine',{method:'POST',body:JSON.stringify(legacy?{email:name,password}:{username:name,password,code})});
      if(res.ok&&data?.guest)return json({guest:true},200,{'Set-Cookie':cookie('kw_session','',0)});
      if(!res.ok||!data?.access_token)return json({error:'ההתחברות נכשלה'},401);
      if(data.role==='seller'){const seller=await upstream('/rest/v1/rpc/kupa_wine_seller_status',{method:'POST',body:'{}'},data.access_token);if(!seller.res.ok||seller.data!==true)return json({error:'אין הרשאה'},403);return json({ok:true,role:'seller'},200,{'Set-Cookie':cookie('kw_session',data.access_token,3600)});}
      const check=await upstream('/rest/v1/kupa_wine_admins?select=user_id',{method:'GET'},data.access_token);
      if(!check.res.ok||!check.data?.length)return json({error:'אין הרשאה למערכת זו'},403);
      return json({ok:true},200,{'Set-Cookie':cookie('kw_session',data.access_token,Math.min(data.expires_in||3600,3600))});
    }
    if(path[0]==='logout'&&method==='POST')return json({ok:true},200,{'Set-Cookie':cookie('kw_session','',0)});
    const token=readCookie(request,'kw_session');
    if(!token)return json({error:'נדרשת התחברות'},401);
    if(path[0]==='session'&&method==='GET'){
      const {res,data}=await upstream('/rest/v1/kupa_wine_admins?select=user_id',{},token);
      if(res.ok&&data?.length)return json({ok:true});const seller=await upstream('/rest/v1/rpc/kupa_wine_seller_status',{method:'POST',body:'{}'},token);return seller.res.ok&&seller.data===true?json({ok:true,role:'seller'}):json({error:'נדרשת התחברות'},401);
    }
    if(path[0]==='seller'&&['snapshot','pay','deliver'].includes(path[1])&&method==='POST'){const {res,data}=await upstream('/rest/v1/rpc/kupa_wine_seller_'+path[1],{method:'POST',body:JSON.stringify(await request.json())},token);return json(res.ok?data:{error:data?.message||'הפעולה נכשלה'},res.ok?200:res.status);}
    if(path[0]==='rpc'&&rpcs.has(path[1])&&method==='POST'){
      const {res,data}=await upstream('/rest/v1/rpc/kupa_wine_'+path[1],{method:'POST',body:JSON.stringify(await request.json())},token);
      return json(res.ok?data:{error:data?.message||'הפעולה נכשלה'},res.ok?200:res.status);
    }
    if(path[0]!=='data'||!resources.has(path[1]))return json({error:'נתיב לא קיים'},404);
    if(method!=='GET'&&!(method==='POST'&&mutable.has(path[1]))&&!(method==='PATCH'&&editable.has(path[1])))return json({error:'פעולה לא מותרת'},405);
    if(method==='PATCH'&&!url.searchParams.has('id')&&!(url.searchParams.has('sale_id')&&url.searchParams.has('product_id')))return json({error:'נדרש מזהה מדויק'},400);
    const {res,data}=await upstream('/rest/v1/kupa_wine_'+path[1]+'?'+url.searchParams.toString(),{method,headers:{Prefer:'return=representation'},...(method==='GET'?{}:{body:JSON.stringify(await request.json())})},token);
    return json(res.ok?data:{error:data?.message||'הפעולה נכשלה'},res.ok?200:res.status);
  }catch(e){return json({error:'אירעה שגיאה בביצוע הפעולה'},500)}
}
