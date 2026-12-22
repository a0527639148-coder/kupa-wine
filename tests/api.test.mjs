import {test} from 'node:test';
import assert from 'node:assert/strict';
import {onRequest} from '../functions/api/[[path]].js';
const env={SUPABASE_URL:'https://example.invalid',SUPABASE_PUBLISHABLE_KEY:'test-server-key'};
function req(path,method='GET',body,headers={}){return {request:new Request('https://app.test/api/'+path.join('/'),{method,headers:{Origin:'https://app.test',...headers},...(body?{body:JSON.stringify(body)}:{})}),params:{path},env}}
test('missing server config is unavailable',async()=>{let r=await onRequest({...req(['session']),env:{}});assert.equal(r.status,503)});
test('unauthenticated request denied',async()=>{let r=await onRequest(req(['data','orders']));assert.equal(r.status,401)});
test('blocks cross-site POST',async()=>{let r=await onRequest(req(['data','orders'],'POST',{}, {Origin:'https://other.test'}));assert.equal(r.status,403)});
test('cannot proxy unrelated tables',async()=>{let r=await onRequest(req(['data','person'],'GET',null,{Cookie:'kw_session=test'}));assert.equal(r.status,404)});
test('cannot edit cash ledger',async()=>{let r=await onRequest(req(['data','cash_movements'],'PATCH',{}, {Cookie:'kw_session=test'}));assert.equal(r.status,405)});
test('login proxy keeps token in HttpOnly cookie',async()=>{let old=globalThis.fetch;globalThis.fetch=async url=>new Response(JSON.stringify(url.includes('/auth/')?{access_token:'private-token',expires_in:3600}:[{user_id:'admin'}]),{status:200});try{let r=await onRequest(req(['login'],'POST',{email:'a@example.test',password:'dummy'}));assert.equal(r.status,200);assert.deepEqual(await r.json(),{ok:true});assert.match(r.headers.get('set-cookie'),/HttpOnly; Secure; SameSite=Strict/);assert.match(r.headers.get('set-cookie'),/kw_session=private-token/)}finally{globalThis.fetch=old}});

test('seller gets limited session and role',async()=>{let old=globalThis.fetch;globalThis.fetch=async url=>new Response(JSON.stringify(url.includes('seller_status')?true:{access_token:'test-seller',role:'seller'}),{status:200});try{const r=await onRequest(req(['login'],'POST',{username:'מוכר',password:'test'}));assert.equal(r.status,200);assert.deepEqual(await r.json(),{ok:true,role:'seller'});}finally{globalThis.fetch=old}});
