import { inflateRawSync } from 'node:zlib';
import test from 'node:test';
import assert from 'node:assert/strict';
import worker, {Reports, reportTitle, readJSON, buildNotifications, reportTags} from './worker.mjs';
const env = {REPORT_MAINTAINER_ID:'524762496373096459',DISCORD_CLIENT_ID:'123', DISCORD_CLIENT_SECRET:'test', DISCORD_PRIVATE_WEBHOOK_URL:'https://discord.com/api/webhooks/456/privatefake', DISCORD_WEBHOOK_URL:'https://discord.com/api/webhooks/123/fake'};
const request = (path, body, token) => new Request('https://relay'+path, {method:'POST',headers:{'Content-Type':'application/json', ...(token ? {Authorization:token}: {})},body:JSON.stringify(body)});
test('OAuth uses fixed callback and PKCE, rejects invalid state', async () => {
  assert.equal((await worker.fetch(new Request('https://relay/auth/discord/start'),env)).status,400);
  const response=await worker.fetch(new Request('https://relay/auth/discord/start?state='+ 'a'.repeat(43)+'&code_challenge='+'b'.repeat(43)),env);
  const target=new URL(response.headers.get('location'));
  assert.equal(target.searchParams.get('code_challenge_method'),'S256');
  assert.equal(target.searchParams.get('scope'),'identify');
  assert.equal(target.searchParams.get('redirect_uri'),'https://starpilot-log-relay.nathan-g-hubbard.workers.dev/auth/discord/callback');
});
test('rejects invalid JSON and missing authentication',async()=>{
  assert.equal((await worker.fetch(request('/auth/discord/exchange',null),env)).status,400);
  assert.equal((await worker.fetch(request('/v1/logs',{}),env)).status,401);
});
test('rejects tokens issued to other applications',async()=>{
  const old=globalThis.fetch;
  globalThis.fetch=async()=>Response.json({application:{id:'456'},scopes:['identify'],user:{id:'789'}});
  try {assert.equal((await worker.fetch(request('/v1/logs',{},'Bearer test'),env)).status,403);} finally {globalThis.fetch=old;}
});
function storage(){
 let values=new Map(), pending=Promise.resolve();
 const store={
  transaction(f){const operation=pending.then(async()=>{const snapshot=new Map(values);try{return await f(store)}catch(e){values=snapshot;throw e}});pending=operation.catch(()=>{});return operation;},
  get:async k=>values.get(k), put:async(k,v)=>values.set(k,structuredClone(v)),setAlarm:async()=>{},
  list:async({prefix='',limit=Infinity}={})=>new Map([...values].filter(([k])=>k.startsWith(prefix)).sort(([a],[b])=>a.localeCompare(b)).slice(0,limit)),
  delete:async k=>values.delete(k)
 };return store;
}
const body={reference:'12345678-1234-1234-1234-123456789abc',description:'Bluetooth failed @everyone',logs:'synthetic diagnostics',user:{id:'789',username:'tester'}};

test('platform maintainer is used on new reports, followups and build notices',async()=>{
 const old=globalThis.fetch;
 try {
  for(const platform of ['android','ios']) {
   const e={...env,ANDROID_REPORT_MAINTAINER_ID:'420178305073938433'}, messages=[];
   const expected=platform==='android'?e.ANDROID_REPORT_MAINTAINER_ID:e.REPORT_MAINTAINER_ID;
   globalThis.fetch=async(url,options)=>{
    if(options.method!=='POST') return Response.json({guild_id:'333',channel_id:String(url).includes('/456/')?'666':'777'});
    if(String(url).includes('/456/')) return Response.json({id:'555',channel_id:'666'});
    messages.push(JSON.parse(options.body));return Response.json({id:'111',channel_id:'222'});
   };
   const object=new Reports({storage:storage()},e);
   assert.equal((await object.fetch(request('/submit',{...body,platform}))).status,200);
   assert.equal((await object.fetch(request('/submit',{...body,platform,reference:'22345678-1234-1234-1234-123456789abc',threadID:'222'}))).status,200);
   const notice={platform,userID:body.user.id,reference:body.reference,version:'1.0.6',build:'124',stage:platform==='android'?'available':'testflight',ready:true,message:'Updated connection recovery.'};
   assert.equal((await (await object.fetch(request('/build-notice',notice))).json()).state,'sent');
   assert.equal(messages.length,3);
   for(const message of messages) {
    assert.deepEqual(message.allowed_mentions.users,['789',expected]);
    assert.ok(message.content.includes('<@'+expected+'>'));
    assert.ok(!message.content.includes('<@'+(platform==='android'?e.REPORT_MAINTAINER_ID:e.ANDROID_REPORT_MAINTAINER_ID)+'>'));
   }
  }
 }finally{globalThis.fetch=old;}
});

test('iOS release key is isolated from Android and requires TestFlight availability',async()=>{
 const calls=[], ios='i'.repeat(43), android='a'.repeat(43);
 const e={...env,IOS_RELEASE_KEY:ios,ANDROID_RELEASE_KEY:android,REPORTS:{idFromName:id=>id,get:()=>({fetch:async(url,options)=>{calls.push({url,body:JSON.parse(options.body)});return Response.json({state:'pending'});}})}};
 const payload={userID:'789',reference:body.reference,version:'1.0.5',build:'123',message:'Updated tunnel sign-in.',available:true};
 const send=(path,key,data=payload,environment=e)=>worker.fetch(request(path,data,'Bearer '+key),environment);
 assert.equal((await send('/v1/ios/build-notice',android)).status,401);
 assert.equal((await send('/v1/android/build-notice',ios)).status,401);
 assert.equal((await send('/v1/ios/build-notice',ios,payload,{...e,IOS_RELEASE_KEY:undefined})).status,503);
 for(const extra of [{platform:'android'},{stage:'archived'},{threadID:'222'},{available:false},{version:'beta'}]) assert.equal((await send('/v1/ios/build-notice',ios,{...payload,...extra})).status,400);
 assert.equal(calls.length,0);
 await send('/v1/ios/build-notice/status',ios,{...payload,available:false});
 assert.ok(calls[0].url.endsWith('/build-notice-status'));
 await send('/v1/ios/build-notice',ios);
 assert.equal(calls[1].body.platform,'ios');assert.equal(calls[1].body.stage,'testflight');assert.equal(calls[1].body.ready,true);
});

test('Android release API fails closed and constrains all forwarded notices',async()=>{
 const key='a'.repeat(43), calls=[];
 const releaseEnv={...env,ANDROID_RELEASE_KEY:key,REPORTS:{idFromName:id=>id,get:id=>({fetch:async(url,options)=>{calls.push({id,url,body:JSON.parse(options.body)});return Response.json({state:'pending'});}})}};
 const payload={userID:'789',reference:body.reference,version:'1.2-beta',build:'123',message:'Updated Bluetooth recovery.',available:true};
 const send=(data=payload,token='Bearer '+key,path='/v1/android/build-notice',e=releaseEnv)=>worker.fetch(request(path,data,token),e);
 assert.equal((await send(payload,undefined,undefined,{...releaseEnv,ANDROID_RELEASE_KEY:undefined})).status,503);
 assert.equal((await send(payload,'Bearer '+'b'.repeat(43))).status,401);
 assert.equal((await send(payload,'')).status,401);
 for (const extra of [{platform:'ios'},{threadID:'123'},{stage:'archived'},{webhook:'https://example.com'}]) assert.equal((await send({...payload,...extra})).status,400);
 assert.equal((await send({...payload,available:false})).status,400);
 assert.equal((await send({...payload,userID:'bad'})).status,400);
 assert.equal(calls.length,0);
 assert.equal((await send({...payload,available:false},'Bearer '+key,'/v1/android/build-notice/status')).status,200);
 assert.ok(calls[0].url.endsWith('/build-notice-status'));
 await send();
 assert.equal(calls[1].id,'789');assert.equal(calls[1].body.platform,'android');assert.equal(calls[1].body.stage,'available');assert.equal(calls[1].body.ready,true);
 assert.ok(!JSON.stringify(calls).includes(key));
});

test('Android release endpoint sends once, status is read-only, and iOS references are rejected',async()=>{
 const store=storage(), key='a'.repeat(43), old=globalThis.fetch;let posts=0;
 const object=new Reports({storage:store},env);
 const e={...env,ANDROID_RELEASE_KEY:key,REPORTS:{idFromName:id=>id,get:()=>({fetch:(url,options)=>object.fetch(new Request(url,options))})}};
 const payload={userID:'789',reference:body.reference,version:'1.2',build:'123',message:'Updated recovery.',available:true};
 const send=path=>worker.fetch(request(path,payload,'Bearer '+key),e);
 const url='https://discord.com/channels/333/222/111';
 await store.put('reference:'+body.reference.toUpperCase(),{threadURL:url});
 await store.put('thread:222',{platform:'ios'});
 assert.equal((await send('/v1/android/build-notice')).status,404);
 await store.put('reference:android:'+body.reference.toUpperCase(),{threadURL:url});
 assert.equal((await send('/v1/android/build-notice')).status,409);
 await store.put('thread:222',{platform:'android'});
 globalThis.fetch=async(url,options)=>{if(options.method==='POST'){posts++;return Response.json({id:'999',channel_id:'222'});}return Response.json({guild_id:'333'});};
 try {
  assert.equal((await (await send('/v1/android/build-notice/status')).json()).state,'pending');assert.equal(posts,0);
  const results=await Promise.all([send('/v1/android/build-notice'),send('/v1/android/build-notice')]);
  await Promise.all(results.map(r=>r.json()));assert.equal(posts,1);
  assert.equal((await (await send('/v1/android/build-notice')).json()).state,'sent');assert.equal(posts,1);
 }finally{globalThis.fetch=old;}
});

async function assertDiagnosticArchive(form) {
  const archive = form.get('files[0]');
  assert.equal(archive.type, 'application/zip');
  assert.equal(archive.name, 'iOS-tester-StarPilot-' + body.reference + '.zip');
  const bytes = Buffer.from(await archive.arrayBuffer());
  assert.equal(bytes.readUInt32LE(0), 0x04034b50);
  const start = 30 + bytes.readUInt16LE(26);
  assert.equal(bytes.subarray(30, start).toString(), 'diagnostics.txt');
  const payloadBytes = bytes.subarray(start, start + bytes.readUInt32LE(18));
  const report = bytes.readUInt16LE(8) === 8 ? inflateRawSync(payloadBytes) : payloadBytes;
  assert.equal(report.toString(), body.logs);
}
test('confirmed report retry returns same thread without another post',async()=>{
 const old=globalThis.fetch;let posts=0;
 globalThis.fetch=async(url,options)=>{
  assert.equal(options.redirect,'manual');
  if(options.method==='POST') {posts++;if(String(url).includes('/456/')) {await assertDiagnosticArchive(options.body);return Response.json({id:'555',channel_id:'666'});} assert.equal(typeof options.body,'string'); assert.ok(!options.body.includes(body.logs)); const payload=JSON.parse(options.body); assert.ok(payload.content.includes('https://discord.com/channels/333/666/555'));assert.deepEqual(payload.allowed_mentions,{parse:[],users:['789','524762496373096459']});assert.ok(payload.content.includes('<@524762496373096459>'));return Response.json({id:'111',channel_id:'222'});}
  return Response.json({guild_id:'333',channel_id:String(url).includes('/456/')?'666':'777'});
 };
 const reports=new Reports({storage:storage(),blockConcurrencyWhile:f=>f()},env);
 try {
  const first=await (await reports.fetch(request('/submit',body))).json();
  const retry=await (await reports.fetch(request('/submit',body))).json();
  assert.deepEqual(first,retry);assert.equal(posts,2);assert.equal(first.threadURL,'https://discord.com/channels/333/222/111');
 }finally{globalThis.fetch=old;}
});
test('uncertain delivery is not automatically sent twice',async()=>{
 const old=globalThis.fetch;let posts=0;
 globalThis.fetch=async(url,options)=>{if(options.method==='POST'){posts++;throw new Error('network lost');}return Response.json({guild_id:'333',channel_id:String(url).includes('/456/')?'666':'777'});};
 const reports=new Reports({storage:storage(),blockConcurrencyWhile:f=>f()},env);
 try {assert.equal((await reports.fetch(request('/submit',body))).status,409);assert.equal((await reports.fetch(request('/submit',body))).status,409);assert.equal(posts,1);}finally{globalThis.fetch=old;}
});

test('AI titles use only descriptions and fall back safely', async () => {
 let received;
 const ai = {run: async (model, input) => { received = {model, input}; return {choices: [{message: {content: 'Wi-Fi and tunnel failed; Bluetooth worked'}}]}; }};
 const example = 'Didn’t connect on wifi or tunnel but did over Bluetooth';
 assert.equal(await reportTitle(ai, example), 'iOS — Wi-Fi and tunnel failed; Bluetooth worked');
 const greeting = 'Hi, my car ping pongs';
 for (const model of [null, {run: async () => ({choices: [{message: {content: greeting}}]})}]) {
   assert.equal(await reportTitle(model, greeting), 'iOS — Car ping-pongs');
 }
 assert.equal(received.model, '@cf/google/gemma-4-26b-a4b-it');
 assert.equal(received.input.messages[1].content, example);
 assert.equal(await reportTitle({run: async () => {throw Error('unavailable')}}, example), 'iOS — ' + example);
});

test('follow-up requires a report owned by this account and posts to its thread', async () => {
 const old = globalThis.fetch; let posted;
 globalThis.fetch = async (url, options) => {
   if (options.method === 'POST') { if(String(url).includes('/456/')) return Response.json({id:'555',channel_id:'666'}); posted = {url: String(url), payload: JSON.parse(options.body)}; return Response.json({id:'444',channel_id:'222'}); }
   return Response.json({guild_id:'333',channel_id:String(url).includes('/456/')?'666':'777'});
 };
 const store=storage(); const reports=new Reports({storage:store},env);
 try {
   assert.equal((await reports.fetch(request('/submit',{...body,threadID:'222'}))).status,403);
   await reports.fetch(request('/submit',body));
   const update={...body, reference:'87654321-1234-1234-1234-123456789abc', threadID:'222'};
   const response=await reports.fetch(request('/submit',update));
   assert.equal(response.status,200);
   assert.equal(new URL(posted.url).searchParams.get('thread_id'),'222');
   assert.equal(posted.payload.thread_name,undefined);
   assert.equal(posted.payload.applied_tags,undefined);
   posted = null;
   assert.equal((await reports.fetch(request('/submit',update))).status,200);
   assert.equal(posted,null);
   const other=new Reports({storage:storage()},env);
   assert.equal((await other.fetch(request('/submit',update))).status,403);
 } finally {globalThis.fetch=old;}
});

for (const mode of ['private-malformed', 'public-network', 'public-malformed']) {
 test(`retry after ${mode} never repeats delivery, including after object recreation`, async () => {
  const old=globalThis.fetch; const posts=[]; const store=storage();
  globalThis.fetch=async(url,options)=>{
   const privateDestination=String(url).includes('/456/');
   if(options.method!=='POST') return Response.json({guild_id:'333',channel_id:privateDestination?'666':'777'});
   posts.push(privateDestination?'private':'public');
   if(mode==='private-http' && privateDestination || mode==='public-http' && !privateDestination) return new Response('',{status:429});
   if(mode==='public-network' && !privateDestination) throw Error('lost response');
   if(mode==='private-malformed' && privateDestination || mode==='public-malformed' && !privateDestination) return Response.json({});
   return Response.json({id:'555',channel_id:privateDestination?'666':'222'});
  };
  try {
   assert.equal((await new Reports({storage:store},env).fetch(request('/submit',body))).status,409);
   assert.equal((await new Reports({storage:store},env).fetch(request('/submit',body))).status,409);
   assert.deepEqual(posts,mode.startsWith('private')?['private']:['private','public']);
   assert.ok(!JSON.stringify([...await store.list()]).includes(body.logs));
  } finally {globalThis.fetch=old;}
 });
}
for (const destination of [undefined, 'http://discord.com/api/webhooks/456/privatefake', env.DISCORD_WEBHOOK_URL]) {
 test(`invalid private destination fails closed: ${destination === undefined ? 'missing' : destination.startsWith('http:') ? 'insecure' : 'same'}`,async()=>{
  const old=globalThis.fetch;globalThis.fetch=async()=>{throw Error('must not send');};
  try {assert.equal((await new Reports({storage:storage()},{...env,DISCORD_PRIVATE_WEBHOOK_URL:destination}).fetch(request('/submit',body))).status,503);}finally{globalThis.fetch=old;}
 });
}

 test('large diagnostics accepted within 16 MiB, auth retains 1 MiB bound', async () => {
  const large={logs:'x'.repeat(2*1024*1024)};
  assert.equal((await readJSON(request('/v1/logs',large),16*1024*1024)).logs.length,large.logs.length);
  await assert.rejects(readJSON(request('/auth/discord/exchange',large)), /too large/);
  await assert.rejects(readJSON(request('/v1/logs',{logs:'x'.repeat(16*1024*1024)}),16*1024*1024), /too large/);
 });

for (const failedStage of ['private', 'public']) {
 test(`definite ${failedStage} rejection resumes without duplicate private delivery`, async()=>{
  const old=globalThis.fetch,posts=[];let failed=false;
  globalThis.fetch=async(url,options)=>{
   const stage=String(url).includes('/456/')?'private':'public';
   if(options.method!=='POST')return Response.json({guild_id:'333',channel_id:stage==='private'?'666':'777'});
   posts.push(stage);
   if(stage===failedStage&&!failed){failed=true;return new Response('',{status:429});}
   return Response.json({id:'555',channel_id:stage==='private'?'666':'222'});
  };
  const store=storage();
  try{
   assert.equal((await new Reports({storage:store},env).fetch(request('/submit',body))).status,503);
   assert.equal((await new Reports({storage:store},env).fetch(request('/submit',{...body,logs:'changed'}))).status,409);
   const obj=new Reports({storage:store},env);
   assert.equal((await obj.fetch(request('/submit',body))).status,200);
   assert.equal((await obj.fetch(request('/submit',body))).status,200);
   assert.deepEqual(posts,failedStage==='private'?['private','private','public']:['private','public','public']);
   const listed=await(await obj.fetch(request('/list',{}))).json();assert.deepEqual(listed.reports.map(x=>x.id),['222']);
   assert.ok(!JSON.stringify([...await store.list()]).includes(body.logs));
  }finally{globalThis.fetch=old;}
 });
}
test('list returns newest 100 reports and excludes delivery records',async()=>{
 const store=storage();for(let i=0;i<105;i++)await store.put('thread:'+String(100000+i),{id:String(100000+i),title:'Report '+i,created:i});
 await store.put('report:any',{status:200});
 const list=await(await new Reports({storage:store},env).fetch(request('/list',{}))).json();
 assert.equal(list.reports.length,100);assert.equal(list.reports[0].id,'100104');assert.equal(list.reports[99].id,'100005');
});
test('final thread and delivery save rolls back together on storage failure',async()=>{
 const old=globalThis.fetch;let posts=0;
 globalThis.fetch=async(url,o)=>{const priv=String(url).includes('/456/');if(o.method==='POST'){posts++;return Response.json({id:'555',channel_id:priv?'666':'222'});}return Response.json({guild_id:'333',channel_id:priv?'666':'777'});};
 const store=storage(),put=store.put;store.put=async(k,v)=>{if(v.status===200)throw Error('storage failed');return put(k,v);};
 try{const obj=new Reports({storage:store},env);assert.equal((await obj.fetch(request('/submit',body))).status,409);assert.equal((await obj.fetch(request('/submit',body))).status,409);assert.equal(posts,2);assert.equal(await store.get('thread:222'),undefined);assert.equal((await store.get('report:'+body.reference)).status,409);}finally{globalThis.fetch=old;}
});
test('concurrent submissions reserve once',async()=>{
 const old=globalThis.fetch;let posts=0;
 globalThis.fetch=async(url,o)=>{const priv=String(url).includes('/456/');if(o.method==='POST'){posts++;return Response.json({id:'555',channel_id:priv?'666':'222'});}return Response.json({guild_id:'333',channel_id:priv?'666':'777'});};
 try{const obj=new Reports({storage:storage()},env);const results=await Promise.all([obj.fetch(request('/submit',body)),obj.fetch(request('/submit',body))]);assert.ok(results.some(r=>r.status===200));assert.equal(posts,2);}finally{globalThis.fetch=old;}
});

test('private forum creates a thread and resumes rejected public delivery without duplicating diagnostics', async () => {
 const old=globalThis.fetch, posts=[]; let rejectPublic=true;
 globalThis.fetch=async(url,options)=>{
  const privateDestination=String(url).includes('/456/');
  if(options.method!=='POST') return Response.json({guild_id:'333',channel_id:privateDestination?'666':'777'});
  posts.push(privateDestination?'private':'public');
  if(privateDestination) {
   const payload=JSON.parse(options.body.get('payload_json'));
   assert.ok(payload.thread_name.startsWith('iOS — '));
   assert.deepEqual(payload.allowed_mentions,{parse:[]});
   await assertDiagnosticArchive(options.body);
   return Response.json({id:'555',channel_id:'888'});
  }
  const payload=JSON.parse(options.body);
  assert.ok(payload.content.includes('https://discord.com/channels/333/888/555'));
  assert.ok(!options.body.includes(body.logs));
  if(rejectPublic){rejectPublic=false;return Response.json({code:50013},{status:403});}
  return Response.json({id:'111',channel_id:'222'});
 };
 const store=storage(), configured={...env,DISCORD_PRIVATE_FORUM:'true'};
 try {
  assert.equal((await new Reports({storage:store},configured).fetch(request('/submit',body))).status,503);
  assert.equal((await new Reports({storage:store},configured).fetch(request('/submit',body))).status,200);
  assert.deepEqual(posts,['private','public','public']);
  assert.ok(!JSON.stringify([...await store.list()]).includes(body.logs));
 }finally{globalThis.fetch=old;}
});

test('private diagnostics post links back to the report thread, and a failed edit never fails the report', async () => {
 for (const editFails of [false, true]) {
  const old=globalThis.fetch, edits=[]; let stored='Diagnostics from <@789> (x)\nReference: '+body.reference;
  globalThis.fetch=async(url,options)=>{
   const privateDestination=String(url).includes('/456/');
   if(String(url).includes('/messages/')) {
    if(options.method==='PATCH') {edits.push(JSON.parse(options.body)); if(editFails) throw Error('down'); stored=edits.at(-1).content; return Response.json({});}
    return Response.json({id:'555',channel_id:'888',content:stored});
   }
   if(options.method!=='POST') return Response.json({guild_id:'333',channel_id:privateDestination?'666':'777'});
   return Response.json(privateDestination?{id:'555',channel_id:'888'}:{id:'111',channel_id:'222'});
  };
  try {
   const response=await new Reports({storage:storage()},{...env,DISCORD_PRIVATE_FORUM:'true'}).fetch(request('/submit',body));
   assert.equal(response.status,200);
   assert.equal(edits.length,1);
   if(!editFails) assert.ok(edits[0].content.endsWith('\nReport thread: https://discord.com/channels/333/222/111'));
  } finally {globalThis.fetch=old;}
 }
});

const notice={userID:'789',reference:body.reference,version:'1.0.3',build:'79',ready:true,message:'Please test Bluetooth and cellular again. @everyone'};
async function noticeStore(){const s=storage();await s.put('thread:222',{id:'222'});await s.put('report:'+body.reference,{status:200,result:{sent:true,threadURL:'https://discord.com/channels/333/222/111'}});return s;}
test('build notice selects one owned thread, mentions reporter and maintainer, and deduplicates concurrent sends',async()=>{
 const old=globalThis.fetch;let posts=0;const s=await noticeStore();const reports=new Reports({storage:s},env);
 globalThis.fetch=async(url,options)=>{
  if(options.method!=='POST')return Response.json({guild_id:'333'});
  posts++;assert.equal(new URL(url).searchParams.get('thread_id'),'222');assert.equal(new URL(url).searchParams.get('wait'),'true');
  const p=JSON.parse(options.body);assert.deepEqual(p.allowed_mentions,{parse:[],users:['789',env.REPORT_MAINTAINER_ID]});assert.equal(p.thread_name,undefined);assert.equal(p.files,undefined);assert.ok(p.content.includes('Build 79'));return Response.json({id:'888',channel_id:'222'});
 };
 try{
  assert.equal((await (await reports.fetch(request('/build-notice-status',notice))).json()).state,'pending');assert.equal(posts,0);
  await Promise.all([reports.fetch(request('/build-notice',notice)),reports.fetch(request('/build-notice',notice))]);
  const restarted=new Reports({storage:s},env);
  assert.equal((await (await restarted.fetch(request('/build-notice',notice))).json()).state,'sent');assert.equal(posts,1);
  await s.delete('report:'+body.reference);
  assert.equal((await (await restarted.fetch(request('/build-notice-status',notice))).json()).state,'sent');
 }finally{globalThis.fetch=old;}
});
test('wrong account, not-ready build, and unconfigured maintainer cannot post notices',async()=>{
 const old=globalThis.fetch;globalThis.fetch=async()=>{assert.fail('No network calls expected')};
 try{
  const empty=new Reports({storage:storage()},env);
  assert.equal((await (await empty.fetch(request('/build-notice',notice))).json()).state,'report_not_found');
  const reports=new Reports({storage:await noticeStore()},env);
  assert.equal((await (await reports.fetch(request('/build-notice',{...notice,ready:false}))).json()).state,'not_ready');
  const missing=new Reports({storage:await noticeStore()},{...env,REPORT_MAINTAINER_ID:''});
  assert.equal((await (await missing.fetch(request('/build-notice',notice))).json()).state,'maintainer_not_configured');
  assert.equal((await worker.fetch(request('/build-notice',notice),env)).status,404);
 }finally{globalThis.fetch=old;}
});
for(const outcome of ['timeout','500','malformed','wrong-thread','403']){
 test(`build notification ${outcome} never duplicates on restart`,async()=>{
  const old=globalThis.fetch;let posts=0;const s=await noticeStore();
  globalThis.fetch=async(url,options)=>{
   if(options.method!=='POST')return Response.json({guild_id:'333'});posts++;
   if(outcome==='timeout')throw Error('lost');
   if(outcome==='500'||outcome==='403')return new Response('',{status:Number(outcome)});
   return Response.json(outcome==='malformed'?{}:{id:'888',channel_id:'999'});
  };
  try{
   await new Reports({storage:s},env).fetch(request('/build-notice',notice));
   const result=await(await new Reports({storage:s},env).fetch(request('/build-notice',notice))).json();
   assert.equal(result.state,outcome==='403'?'rejected':'unconfirmed');assert.equal(posts,1);
  }finally{globalThis.fetch=old;}
 });
}
test('rate-limited notification respects delay then retries only the selected thread',async()=>{
 const old=globalThis.fetch;let posts=0;const s=await noticeStore();const reports=new Reports({storage:s},env);
 globalThis.fetch=async(url,options)=>{if(options.method!=='POST')return Response.json({guild_id:'333'});posts++;return posts===1?Response.json({retry_after:10},{status:429}):Response.json({id:'888',channel_id:'222'});};
 try{
  await reports.fetch(request('/build-notice',notice));await reports.fetch(request('/build-notice',notice));assert.equal(posts,1);
  await s.put('build-notice:ios:1.0.3:79:222',{state:'rate_limited',retryAt:0});
  assert.equal((await(await reports.fetch(request('/build-notice',notice))).json()).state,'sent');assert.equal(posts,2);
 }finally{globalThis.fetch=old;}
});
test('scheduler visits only explicitly selected ready reporters; public status never sends or reveals identities',async()=>{
 const visits=[];const e={...env,BUILD_NOTIFICATIONS:JSON.stringify([notice,{...notice,userID:'456',ready:false}]),REPORTS:{idFromName:id=>id,get:id=>({fetch:async(url)=>{visits.push([id,url]);return Response.json({state:'sent'})}})}};
 await worker.scheduled({},e);assert.deepEqual(visits,[['789','https://reports/build-notice']]);visits.length=0;
 const status=await(await worker.fetch(new Request('https://relay/release-status'),e)).json();
 assert.equal(visits.length,2);assert.ok(visits.every(v=>v[1].endsWith('/build-notice-status')));assert.equal(JSON.stringify(status).includes('789'),false);assert.equal(JSON.stringify(status).includes(body.reference),false);
 visits.length=0;await worker.scheduled({},{...e,BUILD_NOTIFICATIONS:'[]'});assert.equal(visits.length,0);
 await worker.scheduled({},{...e,BUILD_NOTIFICATIONS:JSON.stringify([{...notice,userID:'all'}])});assert.equal(visits.length,0);
});

test('archive notice does not claim TestFlight access',async()=>{
 const old=globalThis.fetch;let posted=false;
 globalThis.fetch=async(url,options)=>{
  if(options.method!=='POST')return Response.json({guild_id:'333'});
  const p=JSON.parse(options.body);assert.ok(p.content.includes('Build 79 archived.'));assert.ok(!p.content.includes('TestFlight'));assert.ok(!p.content.includes('is ready in TestFlight'));posted=true;
  return Response.json({id:'888',channel_id:'222'});
 };
 try{const r=new Reports({storage:await noticeStore()},env);assert.equal((await (await r.fetch(request('/build-notice',{...notice,stage:'archived'}))).json()).state,'sent');assert.ok(posted);}finally{globalThis.fetch=old;}
});


test('platform API defaults to iOS, forwards Android and rejects unknown values', async()=>{
 const old=globalThis.fetch; const calls=[];
 globalThis.fetch=async()=>Response.json({application:{id:'123'},scopes:['identify'],user:{id:'789'}});
 const e={...env,REPORTS:{idFromName:id=>id,get:id=>({fetch:async(url,o)=>{calls.push(JSON.parse(o.body));return Response.json({reports:[]});}})}};
 try {
  for(const platform of [undefined,'ios','android']) {
   assert.equal((await worker.fetch(request('/v1/reports',{platform},'Bearer test'),e)).status,200);
   assert.equal(calls.at(-1).platform,platform??'ios');
  }
  for(const platform of [null,'Android','web',1]) assert.equal((await worker.fetch(request('/v1/logs',{...body,platform},'Bearer test'),e)).status,400);
 }finally{globalThis.fetch=old;}
});

test('Android titles, tags, private attachment, thread filtering and follow-up isolation',async()=>{
 const old=globalThis.fetch; const posts=[]; const s=storage();
 await s.put('thread:999',{id:'999',title:'legacy iOS',created:1});
 globalThis.fetch=async(url,o)=>{
  const priv=String(url).includes('/456/');
  if(o.method!=='POST')return Response.json({guild_id:'333',channel_id:priv?'666':'777'});
  if(priv){assert.equal(await o.body.get('files[0]').text(),body.logs);return Response.json({id:'555',channel_id:'666'});}
  posts.push(JSON.parse(o.body));return Response.json({id:'111',channel_id:'222'});
 };
 try{
  const r=new Reports({storage:s},{...env,FORUM_TAG_IDS:'11',ANDROID_FORUM_TAG_IDS:'22'});
  const android={...body,platform:'android'};
  assert.equal((await r.fetch(request('/submit',android))).status,200);
  assert.ok(posts[0].thread_name.startsWith('Android — '));assert.deepEqual(posts[0].applied_tags,['22']);
  assert.ok(!JSON.stringify(posts).includes(body.logs));
  assert.equal((await s.get('thread:222')).platform,'android');
  assert.deepEqual((await(await r.fetch(request('/list',{}))).json()).reports.map(x=>x.id),['999']);
  assert.deepEqual((await(await r.fetch(request('/list',{platform:'android'}))).json()).reports.map(x=>x.id),['222']);
  assert.equal((await r.fetch(request('/submit',{...body,threadID:'222'}))).status,409);
  assert.equal((await r.fetch(request('/submit',{...android,threadID:'999'}))).status,409);
  assert.equal((await r.fetch(request('/submit',android))).status,200);assert.equal(posts.length,1);
  assert.equal((await r.fetch(request('/submit',{...android,reference:'87654321-1234-1234-1234-123456789abc',threadID:'222'}))).status,200);
  assert.equal(posts[1].thread_name,undefined);
 }finally{globalThis.fetch=old;}
});

test('legacy iOS notification receipts survive migration without resending',async()=>{
 const old=globalThis.fetch;globalThis.fetch=async()=>assert.fail('must not resend');
 try{for(const state of ['sent','unconfirmed','rejected']){
  const s=await noticeStore();await s.put('build-notice:1.0.3:79:222',{state});
  const r=new Reports({storage:s},env);
  assert.equal((await(await r.fetch(request('/build-notice',{...notice,platform:'ios'}))).json()).state,state);
 }}finally{globalThis.fetch=old;}
});

test('Android notification has separate dedup key and requires Android report and availability',async()=>{
 const old=globalThis.fetch;let posts=0;const s=storage();
 await s.put('thread:222',{id:'222',platform:'android'});
 await s.put('reference:android:'+body.reference.toUpperCase(),{threadURL:'https://discord.com/channels/333/222/111'});
 await s.put('build-notice:1.0.3:79:222',{state:'sent'});
 globalThis.fetch=async(url,o)=>{if(o.method!=='POST')return Response.json({guild_id:'333'});posts++;assert.ok(JSON.parse(o.body).content.includes('Android Build 79 ready'));return Response.json({id:'888',channel_id:'222'});};
 const android={...notice,platform:'android',stage:'available'};
 try{
  assert.equal(buildNotifications({BUILD_NOTIFICATIONS:JSON.stringify([{...android,stage:'testflight'}])}).length,0);
  assert.equal(buildNotifications({BUILD_NOTIFICATIONS:JSON.stringify([{...android,version:'2.0-beta+3',build:'2147483647'}])}).length,1);
  const r=new Reports({storage:s},env);
  await r.fetch(request('/build-notice',android));await r.fetch(request('/build-notice',android));assert.equal(posts,1);
  assert.equal((await s.get('build-notice:android:1.0.3:79:222')).state,'sent');
  await s.put('thread:222',{id:'222',platform:'ios'});
  assert.equal((await(await r.fetch(request('/build-notice',android))).json()).state,'platform_mismatch');assert.equal(posts,1);
 }finally{globalThis.fetch=old;}
});


test('description topics add tags without changing status or exceeding five tags',()=>{
 const e={IOS_FORUM_TAG_IDS:'1,2',ANDROID_FORUM_TAG_IDS:'1,3',CARPLAY_FORUM_TAG_ID:'4',NAVIGATION_FORUM_TAG_ID:'5',GALAXY_FORUM_TAG_ID:'6'};
 assert.deepEqual(reportTags(e,'ios','Bluetooth disconnected'),['1','2']);
 assert.deepEqual(reportTags(e,'android','CarPlay navigation cannot open the Galaxy tunnel'),['1','3','4','5','6']);
 assert.deepEqual(reportTags(e,'ios','CAR PLAY map directions'),['1','2','4','5']);
 assert.deepEqual(reportTags(e,'ios','Galaxy Tunnel login fails'),['1','2','6']);
 assert.deepEqual(reportTags(e,'ios','fixed, closed, in progress'),['1','2']);
 assert.deepEqual(reportTags(e,'ios','navigator mapping tunneling'),['1','2']);
 assert.deepEqual(reportTags({...e,GALAXY_FORUM_TAG_ID:'2'},'ios','Galaxy'),['1','2']);
 assert.deepEqual(reportTags({...e,CARPLAY_FORUM_TAG_ID:'invalid'},'ios','CarPlay'),['1','2']);
});

for(const platform of ['ios','android']) test(platform+' bot report pings its maintainer and resumes after public rejection', async t=>{
  const store=storage();
  const botEnv={...env,ANDROID_REPORT_MAINTAINER_ID:'420178305073938433',DISCORD_PUBLIC_KEY:'configured',DISCORD_BOT_TOKEN:'bot-test',DISCORD_PRIVATE_FORUM:'true'};
  const service=new Reports({storage:store},botEnv);
  const posts=[];
  t.mock.method(globalThis,'fetch',async(url,options)=>{
    const path=new URL(url).pathname;
    if(options.method!=='POST')return Response.json({guild_id:'333',channel_id:path.includes('/456/')?'666':'777'});
    assert.equal(options.headers.Authorization,'Bot bot-test');
    if(path==='/api/v10/channels/666/threads'){
      posts.push('private');
      assert.ok(options.body.get('files[0]').size>0);
      const fields=JSON.parse(options.body.get('payload_json'));
      assert.ok(fields.name);assert.ok(fields.message.components[0].components[0].content.includes(body.reference));
      return Response.json({id:'888',parent_id:'666',message:{id:'888',channel_id:'888'}});
    }
    assert.equal(path,'/api/v10/channels/777/threads');
    posts.push('public');
    const fields=JSON.parse(options.body);
    const embed=JSON.stringify(fields.message.embeds[0]);
    assert.ok(embed.includes('/333/888/888'));assert.ok(fields.name);
    assert.ok(!embed.includes(body.logs));
    assert.ok(!/wiki|donat/i.test(embed));
    const maintainer=platform==='ios'?env.REPORT_MAINTAINER_ID:botEnv.ANDROID_REPORT_MAINTAINER_ID;
    assert.deepEqual(fields.message.allowed_mentions.users,[body.user.id,maintainer]);
    assert.ok(fields.message.components[0].components.every(button=>button.custom_id.includes(':'+platform+':')));
    if(posts.length===2)return new Response('',{status:429});
    return Response.json({id:'222',parent_id:'777',message:{id:'222',channel_id:'222'}});
  });
  assert.equal((await service.fetch(request('/submit',{...body,platform}))).status,503);
  assert.equal((await service.fetch(request('/submit',{...body,platform}))).status,200);
  assert.deepEqual(posts,['private','public','public']);
  const record=await (await service.fetch(request('/dashboard-record',{userID:body.user.id,reference:body.reference,platform}))).json();
  assert.equal(record.botPublic,true);
  assert.equal(record.botPrivateURL,'https://discord.com/channels/333/888/888');
});

test('recaptured Galaxy logs resume after private rejection and use the verified private webhook',async t=>{
  const store=storage();
  const channel='222';
  await store.put('thread:'+channel,{platform:'ios',title:'Lost nav'});
  const service=new Reports({storage:store},{...env,DISCORD_BOT_TOKEN:'bot-test',DISCORD_PRIVATE_FORUM:'true'});
  const sends=[];
  let first=true;
  t.mock.method(globalThis,'fetch',async(url,options)=>{
    const path=new URL(url).pathname;
    if(path.endsWith('/channels/222') && options.method!=='POST')
      return Response.json({id:channel,type:11,parent_id:'1565235002734809168',applied_tags:[]});
    if(options.method!=='POST') return Response.json({guild_id:'333',channel_id:path.includes('/456/')?'666':'777'});
    if(path.endsWith('/channels/666/threads')){
      sends.push('private bot');
      return new Response('',{status:first?429:403});
    }
    if(path.includes('/webhooks/456/')){
      sends.push('private webhook');
      assert.equal(JSON.parse(options.body.get('payload_json')).thread_name,'Lost nav');
      assert.ok(options.body.get('files[0]').size>0);
      return Response.json({id:'888',channel_id:'888'});
    }
    assert.ok(path.endsWith('/channels/222/messages'));
    sends.push('public receipt');
    assert.ok(JSON.stringify(JSON.parse(options.body).embeds).includes('/333/888/888'));
    return Response.json({id:'111',channel_id:channel});
  });
  const send=logs=>service.fetch(request('/submit',{...body,source:'galaxy',deviceCapture:true,threadID:channel,platform:'ios',logs}));
  assert.equal((await send('capture 1')).status,503);
  first=false;
  assert.equal((await send('capture 2')).status,200);
  assert.equal((await send('capture 3')).status,200);
  assert.deepEqual(sends,['private bot','private bot','private webhook','public receipt']);
});

test('Galaxy lists match the capture type, including identifiable legacy threads',async()=>{
 const store=storage(), owner=new Reports({storage:store},env);
 const records=[
   ['1','iOS — Lost nav','ios'],['2','Galaxy — Pairing','ios'],
   ['3','StarPort — Black screen','android'],['4','Renamed','ios','controller'],
   ['5','Renamed','android','connection'],['6','Renamed','android','starport']
 ];
 for(const [id,title,platform,reportKind] of records)await store.put('thread:'+id,{id,title,platform,reportKind,created:Number(id)});
 const list=async(kind,platform)=>(await (await owner.fetch(request('/list',{kind,platform}))).json()).reports.map(r=>r.id);
 assert.deepEqual(await list('connection','ios'),['1']);
 assert.deepEqual(await list('controller','ios'),['4']);
 assert.deepEqual(await list('connection','android'),['5']);
 assert.deepEqual(await list('starport','android'),['6','3']);
});

test('an active staff log request makes its thread eligible for the requested category',async()=>{
 const store=storage(),owner=new Reports({storage:store},env);
 await store.put('thread:1',{id:'1',platform:'ios',reportKind:'connection',requestedLogKinds:{controller:Date.now()+60000,starport:Date.now()-1}});
 const list=async kind=>(await (await owner.fetch(request('/list',{kind,platform:'ios'}))).json()).reports.map(r=>r.id);
 assert.deepEqual(await list('controller'),['1']);
 assert.deepEqual(await list('starport'),[]);
});

test('controller titles and automatic tags are independent of phone platform',async()=>{
 const tags={IOS_FORUM_TAG_IDS:'1,2',ANDROID_FORUM_TAG_IDS:'3,4',CONTROLLER_FORUM_TAG_ID:'888'};
 for(const platform of ['ios','android']){
   assert.match(await reportTitle(null,'test',platform,'controller'),/^Bluetooth controller — /);
   assert.deepEqual(reportTags(tags,platform,'test','controller'),['1565236988913913887','888']);
 }
});

test('Galaxy controller reports mention Di and apply the configured controller tag',async t=>{
  const config={...env,CONTROLLER_REPORT_MAINTAINER_ID:'420178305073938433',CONTROLLER_FORUM_TAG_ID:'1574995679451943004'};
  let publicPost;
  t.mock.method(globalThis,'fetch',async(url,options)=>{
    const priv=String(url).includes('/456/');
    if(options.method!=='POST')return Response.json({guild_id:'333',channel_id:priv?'666':'777'});
    if(!priv)publicPost=JSON.parse(options.body);
    return Response.json({id:'123',channel_id:priv?'666':'777'});
  });
  const owner=new Reports({storage:storage()},config);
  assert.equal((await owner.fetch(request('/submit',{...body,source:'galaxy',controllerLog:true,platform:'ios'}))).status,200);
  assert.deepEqual(publicPost.allowed_mentions.users,[body.user.id,config.CONTROLLER_REPORT_MAINTAINER_ID]);
  assert.ok(publicPost.content.includes('<@'+config.CONTROLLER_REPORT_MAINTAINER_ID+'>'));
  assert.deepEqual(publicPost.applied_tags,['1565236988913913887',config.CONTROLLER_FORUM_TAG_ID]);
});

test('Galaxy-first mobile reports appear in the phone picker and receive a follow-up in the same thread',async t=>{
  const publicPosts=[], privatePosts=[];
  t.mock.method(globalThis,'fetch',async(url,opts)=>{
    const priv=String(url).includes('/456/');
    if(opts.method!=='POST')return Response.json({guild_id:'333',channel_id:priv?'666':'777'});
    if(priv)privatePosts.push(JSON.parse(opts.body.get('payload_json')));
    else publicPosts.push(JSON.parse(opts.body));
    return Response.json({id:priv?'555':'111',channel_id:priv?'666':'222'});
  });
  for(const platform of ['ios','android']){
    publicPosts.length=0;
    const owner=new Reports({storage:storage()},env);
    const form=new FormData();
    form.set('metadata',JSON.stringify({...body,source:'galaxy',platform,deviceCapture:true,publicSummary:'Bluetooth bridge: active',deviceSummary:'Bluetooth bridge: active'}));
    form.set('archive',new Blob(['fixture'],{type:'application/zip'}),'capture.zip');
    const created=await owner.fetch(new Request('https://reports/submit-stage',{method:'POST',body:form}));
    assert.equal(created.status,200);
    const picker=await owner.fetch(request('/list',platform==='ios'?{}:{platform}));
    assert.deepEqual((await picker.json()).reports.map(item=>item.id),['222']);
    const reply=await owner.fetch(request('/submit',{...body,platform,threadID:'222',reference:crypto.randomUUID()}));
    assert.equal(reply.status,200);
    assert.equal(publicPosts.length,2);
    assert.match(publicPosts[0].content,/Bluetooth bridge: active/);
    assert.match(privatePosts.at(-2).content,/Bluetooth bridge: active/);
    assert.ok(publicPosts[0].thread_name);
    assert.equal(publicPosts[1].thread_name,undefined);
  }
});
