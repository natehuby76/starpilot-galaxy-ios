export const dashboardHTML=String.raw`<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="theme-color" content="#0d1018"><title>StarPilot · Release desk</title>
<style nonce="{{nonce}}">
#unlock{margin-top:20px;width:100%}#useCommit{margin-top:14px}:root{color-scheme:dark;font:15px/1.5 system-ui,-apple-system,sans-serif;background:#0d1018;color:#edf0f8}*{box-sizing:border-box}body{margin:0}button,input,select,textarea{font:inherit}button,a,input,select,textarea{outline-offset:4px}button{cursor:pointer;border:1px solid #3c4258;border-radius:10px;background:#22283a;color:inherit;padding:10px 15px}button:hover{background:#323b53}button:disabled{opacity:.45;cursor:default}.primary{background:#a9f1cc;color:#10271c;border-color:transparent;font-weight:700}.primary:hover{background:#c5ffdf}input,select,textarea{width:100%;color:#edf0f8;background:#111724;border:1px solid #3c4258;border-radius:9px;padding:11px}textarea{min-height:130px;resize:vertical}label{display:block;font-size:13px;color:#b7c0d6;margin:15px 0 7px}h1,h2,h3,p{margin:0}h1{font-size:28px;letter-spacing:-.8px}h2{font-size:19px}h3{font-size:15px}a{color:#b6c6ff}header{padding:24px 32px;border-bottom:1px solid #282f40;display:flex;align-items:center;justify-content:space-between;gap:20px}.brand{display:flex;align-items:center;gap:13px}.logo{background:#b9a3ff;color:#171127;border-radius:13px;width:42px;height:42px;display:grid;place-items:center;font-size:24px}.muted{color:#9ba7bd;font-size:13px}.eyebrow{text-transform:uppercase;letter-spacing:2px;font-size:11px;color:#a9f1cc;margin-bottom:6px}.tag{background:#283b36;color:#a9f1cc;padding:4px 10px;border-radius:20px;font-size:12px}main{max-width:1440px;margin:auto;padding:30px}#login{max-width:450px;margin:45px auto;padding:30px;background:#191f2d;border:1px solid #30384d;border-radius:18px}#login p{margin-top:12px}.topline{display:flex;align-items:center;justify-content:space-between;margin-bottom:22px;gap:12px}.grid{display:grid;grid-template-columns:minmax(270px,.9fr) minmax(390px,1.4fr) minmax(260px,.8fr);gap:20px;align-items:start}.panel{background:#171d2a;border:1px solid #2b3347;border-radius:16px;padding:22px}.panel h2{margin-bottom:5px}.report{display:block;width:100%;text-align:left;margin:9px 0;padding:13px;border-color:#30384c;background:#1c2333}.report.active{border-color:#b9a3ff;background:#302a46}.report span{display:block}.report .title{font-weight:600;margin:3px 0}.report .meta{font-size:12px;color:#a9b4c9}.row{display:flex;gap:12px}.row>*{flex:1}.divider{border-top:1px solid #30384b;margin:20px 0}.commit{display:block;text-align:left;width:100%;margin-top:10px;padding:12px;background:#1a2130}.commit.selected{border-color:#a9f1cc}.commit small{display:block;color:#98a6bd;margin-top:5px}.check{display:flex;align-items:start;gap:10px;font-size:14px;margin:18px 0}.check input{width:18px;height:18px;margin-top:3px;flex-shrink:0}.notice{padding:14px;border-radius:10px;background:#222c40;color:#c4d3ec;font-size:13px;margin-top:16px}#status{white-space:pre-wrap;max-width:1100px;margin:0 auto 18px;padding:12px 16px;border-left:3px solid #a9f1cc;background:#1b2530}#status:empty{display:none}#preview{white-space:pre-wrap;background:#101621;border:1px solid #3e4961;padding:16px;border-radius:10px;min-height:90px;margin:12px 0}details{margin-top:22px}summary{cursor:pointer;color:#b4c1d8;font-size:13px}#reportList{max-height:65vh;overflow:auto}#commitList{max-height:58vh;overflow:auto}.actions{display:flex;gap:10px;flex-wrap:wrap}.hidden,[hidden]{display:none!important}footer{padding:16px 30px;color:#7f8ca5;font-size:12px;text-align:center}@media(max-width:1120px){.grid{grid-template-columns:minmax(240px,.8fr) minmax(360px,1.2fr)}.github{grid-column:1/-1}#commitList{display:grid;grid-template-columns:1fr 1fr;gap:10px;max-height:300px}}@media(max-width:700px){header,main{padding:18px}.grid{display:block}.panel{margin-bottom:16px}.topline{align-items:start}#commitList{display:block}.row{display:block}h1{font-size:23px}}
#reportIndex{max-width:840px;margin:auto}#reportDetail{max-width:1080px;margin:auto}#selectedLabel{margin:18px 0}#reportDetail .grid{grid-template-columns:minmax(0,3fr) minmax(0,2fr)}#reportDetail .github{grid-column:auto}#reportList{max-height:none;overflow:visible}

/* Keep the same report and draft mounted as the display changes width. */
#desk { overflow-wrap: anywhere }
#desk .panel, #desk .row > *, header .actions { min-width: 0 }
#desk button, #desk summary, #logout { min-height: 44px }
#desk summary { align-content: center }
button:active:not(:disabled) { transform: translateY(1px); filter: brightness(1.18) }
#driveStatus { margin-top: 8px; color: #a9f1cc }
#driveStatus[data-error] { color: #ffb7b7 }
#driveStatus:empty, #reviewStatus:empty { display: none }
@media (max-width: 700px) {
  header { flex-wrap: wrap; gap: 8px 16px }
  header, main { padding: clamp(10px, 3vw, 18px) }
  .panel, #login { padding: clamp(12px, 4vw, 22px) }
  #login { margin: 18px auto }
  .topline { flex-wrap: wrap; align-items: center }
  #desk .actions > button { flex: 1 1 12rem }
  input, select, textarea { font-size: 16px }
}
@media (min-width: 701px) and (max-width: 1120px) {
  #reportDetail .grid { grid-template-columns: repeat(2, minmax(0, 1fr)); gap: clamp(18px, 4vw, 44px) }
  #reportDetail #commitList { display: block }
}
</style></head><body>
<header><div class="brand"><div class="logo">✦</div><div><strong>StarPilot</strong><div class="muted">Release desk</div></div></div><div class="actions"><span id="scope" class="tag" hidden></span><button id="logout" hidden>Lock dashboard</button></div></header>
<main><div id="status" role="status" aria-live="polite"></div>
<form id="login"><div class="eyebrow">Developer access</div><h1>Your reports. One place.</h1><p class="muted">Choose your platform and sign in. If this is your first visit, use your setup link to choose a password.</p><label for="platform">Platform</label><select id="platform"><option value="ios">iOS</option><option value="android">Android</option></select><label for="key">Password</label><input id="key" type="password" autocomplete="current-password" required minlength="8" maxlength="128"><button class="primary" id="unlock" type="submit">Sign in</button></form>
<section id="desk" hidden><section id="reportIndex" class="panel"><div class="topline"><h1>Reports</h1><button id="refresh">Refresh reports</button></div><p class="muted" id="reportCount">Loading…</p><label for="search">Find a report</label><input id="search" placeholder="Name, title, reference or thread link"><div id="reportList"></div><button id="more" hidden>Load more</button>
<details><summary>Bring in an older report</summary><p class="muted">Paste the original Discord report with its reporter mention and reference. The server verifies the stored destination.</p><label for="oldReport">Original report</label><textarea id="oldReport" placeholder="Report from &lt;@…&gt; … Reference: …"></textarea><button id="import">Find and add report</button></details></section>
<section id="reportDetail" hidden><button id="backReports">← Back to reports</button><h1 id="selectedLabel" tabindex="-1"></h1><label id="submissionPicker" hidden>Submission<select id="submission"></select></label><div class="grid"><section class="panel"><a id="thread" hidden target="_blank" rel="noopener noreferrer">Open Discord thread ↗</a><label for="logKind">Logs to request</label><select id="logKind"><option value="connection">Phone app · Wi-Fi, Tunnel or Bluetooth pairing</option><option value="controller">Physical controller · pairing or button inputs</option><option value="drive">Driving route or segment</option></select><button id="driveLink">Create request link</button><button id="postDrive">Send link to thread</button><input id="driveURL" readonly hidden aria-label="Requested log link"><p id="driveStatus" role="status" aria-live="polite"></p><button id="reviewCodex">Review with Codex</button><p id="reviewStatus" role="status" aria-live="polite"></p><details><summary>Codex destination</summary><label for="codexChat">Chat ID or Codex chat link</label><input id="codexChat" autocomplete="off" placeholder="Default chat on this PC"><button id="saveChat">Save destination</button></details><details><summary>Thread tags</summary><button id="postControls">Add bot controls to thread</button><button id="loadTags">Load current tags</button><p id="tagMessage" class="muted"></p><div id="tagControls" hidden><label for="tagStatus">Status</label><select id="tagStatus"><option>Open</option><option>In Progress</option><option>Closed</option></select><label class="check"><input type="checkbox" id="tagNavigation">Navigation</label><label class="check"><input type="checkbox" id="tagCarPlay">CarPlay</label><label class="check"><input type="checkbox" id="tagGalaxy">Galaxy</label><button id="saveTags">Save tags</button></div></details><div class="row"><div><label for="version">App version</label><input id="version" placeholder="1.0.6" maxlength="64"></div><div><label for="build">Build number</label><input id="build" placeholder="105" inputmode="numeric" maxlength="10"></div></div><label for="message">Update for this report</label><textarea id="message" maxlength="1200" placeholder="Describe only the changes relevant to this person's issue."></textarea><div class="muted">Avoid promising a fix that hasn't been verified.</div><label class="check"><input id="available" type="checkbox"><span id="availableLabel">I confirmed this reporter can access this build in TestFlight.</span></label><div class="actions"><button id="check">Check delivery status</button><button id="review" class="primary">Review message</button></div><section id="reviewBox" hidden><div class="divider"></div><h3>Message preview</h3><p class="muted" id="previewDestination"></p><div id="preview"></div><button id="send" class="primary">Send to this thread</button><button id="cancel">Back to editing</button></section><div class="notice">A GitHub commit does not prove a build is available. Confirm TestFlight or Android release access before sending. Duplicate notices for the same version, build and thread are blocked.</div></section>
<aside class="panel github"><h2>GitHub changes</h2><p class="muted" id="repo"></p><p class="muted">Select a commit to start a draft. Edit it to fit the selected report.</p><div id="commitList"></div><button id="useCommit" disabled>Use selected commit summary</button></aside></div></section></section></main><footer>Private diagnostics stay in Discord · No automatic build or tester-group changes</footer>
<script nonce="{{nonce}}">
let tagSnapshot=null;
const el=id=>document.getElementById(id);let key='',platform='ios',reports=[],cursor=null,selected=null,commit=null,reviewed=null,busy=false,configured=true;
let setupInvite='',authStateSequence=0,authStateReady=false;
function readSetupLink(){const params=new URLSearchParams(location.hash.slice(1)||location.search||'');const chosen=params.get('platform')||location.pathname.split('/')[2];if(['ios','android'].includes(chosen))el('platform').value=chosen;setupInvite=params.get('invite')||'';history.replaceState(null,'','/dashboard/'+el('platform').value);}
readSetupLink();window.addEventListener('hashchange',()=>{if(busy)return;lock();readSetupLink();authState();});
const status=text=>{el('status').textContent=text;};
async function api(path,body){const r=await fetch('/v1/'+platform+'/'+path,{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Session '+key},body:JSON.stringify(body||{}),redirect:'error',signal:AbortSignal.timeout(45000)});const data=await r.json();if(!r.ok)throw Error(data.error||data.state||'Request failed');return data;}
function invalidate(){reviewed=null;el('reviewBox').hidden=true;}
function lock(){listScroll=0;listFocus=null;el('reportIndex').hidden=false;el('reportDetail').hidden=true;el('driveURL').value='';el('driveURL').hidden=true;key='';reports=[];selected=null;commit=null;cursor=null;invalidate();el('key').value='';el('desk').hidden=true;el('login').hidden=false;el('logout').hidden=true;el('scope').hidden=true;el('reportList').replaceChildren();el('commitList').replaceChildren();el('message').value='';el('oldReport').value='';el('available').checked=false;el('thread').hidden=true;el('thread').removeAttribute('href');el('selectedLabel').textContent='Select a report to begin.';el('preview').textContent='';el('previewDestination').textContent='';el('repo').textContent='';el('search').value='';el('version').value='';el('build').value='';status('Dashboard locked.');}
async function run(fn){if(busy)return;busy=true;document.querySelectorAll('button').forEach(b=>b.disabled=true);try{await fn();}catch(e){status(e.name==='TimeoutError'||e instanceof TypeError?'Connection interrupted. Check delivery status before attempting another send.':e.message);}finally{busy=false;document.querySelectorAll('button').forEach(b=>b.disabled=false);el('useCommit').disabled=!commit;}}
let listScroll=0,listFocus=null;
function showReports(){
  el('reportDetail').hidden=true;
  el('reportIndex').hidden=false;
  status('');
  listFocus?.focus({preventScroll:true});
  window.scrollTo(0,listScroll);
}
el('backReports').onclick=()=>{if(history.state?.report)history.back();else showReports();};
window.addEventListener('popstate',e=>{
  if(!key)return;
  const r=reports.find(row=>row.reference===e.state?.report);
  if(r)selectReport(r,false);else showReports();
});
function selectReport(r,push=true){
  if(!el('reportIndex').hidden){listScroll=window.scrollY;listFocus=document.activeElement;}
  if(push)history.pushState({report:r.reference},'');
  if(selected?.reference!==r.reference){el('message').value='';el('available').checked=false;}
  el('reportIndex').hidden=true;el('reportDetail').hidden=false;status('');window.scrollTo(0,0);
el('logKind').value='connection';el("driveURL").hidden=true;el("driveURL").value="";driveStatus('');el('reviewStatus').textContent='';tagSnapshot=null;el('tagControls').hidden=true;el('tagMessage').textContent='';selected=r;invalidate();el('selectedLabel').textContent=r.reporter+' · '+r.title;el('thread').href=r.threadURL;el('thread').hidden=false;const historyRows=threadSubmissions(r);el('submission').replaceChildren();
for(const row of historyRows){const option=document.createElement('option');option.textContent=new Date(row.created).toLocaleString()+' · '+row.reference.slice(0,8);option.value=row.reference;el('submission').append(option);}
el('submission').value=r.reference;el('submissionPicker').hidden=historyRows.length<2;el('selectedLabel').focus({preventScroll:true});}
function threadKey(r){return r.userID+'|'+r.threadURL.split('/').slice(0,6).join('/');}
function threadSubmissions(r){return reports.filter(row=>threadKey(row)===threadKey(r)).sort((a,b)=>b.created-a.created);}
el('submission').onchange=()=>{const row=threadSubmissions(selected).find(r=>r.reference===el('submission').value);if(row)selectReport(row);};
function renderReports(){const q=el('search').value.toLowerCase();el('reportList').replaceChildren();const tickets=new Set(reports.map(threadKey)),shown=new Set();
el('reportCount').textContent=tickets.size+' reports loaded';for(const r of reports.filter(r=>[r.reporter,r.title,r.reference,r.threadURL].join(' ').toLowerCase().includes(q))){const id=threadKey(r);if(shown.has(id))continue;shown.add(id);const b=document.createElement('button');b.className='report'+(selected?.reference===r.reference&&selected?.userID===r.userID?' active':'');for(const [text,cls] of [[r.reporter,'meta'],[r.title,'title'],[new Date(r.created).toLocaleDateString()+' · '+r.reference.slice(0,8),'meta']]){const span=document.createElement('span');span.textContent=text;span.className=cls;b.append(span);}b.onclick=()=>selectReport(r);el('reportList').append(b);}if(!el('reportList').children.length){const p=document.createElement('p');p.className='notice';p.textContent=reports.length?'No matching reports.':'No reports indexed yet. New reports appear automatically; older reports can be added below.';el('reportList').append(p);}el('more').hidden=!cursor;}
async function loadReports(more=false){const data=await api('dashboard/reports',{cursor:more?cursor:null});reports=more?reports.concat(data.reports):data.reports;cursor=data.cursor;renderReports();}
async function loadCommits(){try{let data;try{data=await api('dashboard/commits');}catch{const source=platform==='ios'?{repo:'natehuby76/starpilot-galaxy-ios',branch:'ios-companion-dev'}:{repo:'dirwin31/StarPilotAndroid',branch:'Play-Dev'};const response=await fetch('https://api.github.com/repos/'+source.repo+'/commits?sha='+encodeURIComponent(source.branch)+'&per_page=30',{headers:{Accept:'application/vnd.github+json'},credentials:'omit',referrerPolicy:'no-referrer',redirect:'error',signal:AbortSignal.timeout(15000)});if(!response.ok)throw Error('GitHub is temporarily unavailable. You can still write an update manually.');const rows=await response.json();data={source,commits:rows.filter(c=>/^[a-f0-9]{40}$/.test(c.sha||'')).map(c=>({sha:c.sha,title:String(c.commit?.message||'').split('\n')[0].slice(0,300),date:c.commit?.committer?.date}))};}el('repo').textContent=data.source.repo+' · '+data.source.branch;el('commitList').replaceChildren();for(const c of data.commits){const b=document.createElement('button');b.className='commit';const title=document.createElement('span');title.textContent=c.title;const small=document.createElement('small');small.textContent=c.sha.slice(0,7)+' · '+new Date(c.date).toLocaleDateString();b.append(title,small);b.onclick=()=>{commit=c;el('commitList').querySelectorAll('button').forEach(x=>x.classList.remove('selected'));b.classList.add('selected');el('useCommit').disabled=false;};el('commitList').append(b);}}catch(e){el('repo').textContent=e.message;}}
function payload(requireReady){if(!selected)throw Error('Select a report first.');const version=el('version').value.trim(),build=el('build').value.trim(),message=el('message').value.trim();if(!(platform==='ios'?/^\d{1,4}\.\d{1,4}(\.\d{1,4})?$/:/^[A-Za-z0-9][A-Za-z0-9._+-]{0,63}$/).test(version))throw Error('Enter an app version such as 1.0.6.');if(!/^[1-9]\d{0,9}$/.test(build))throw Error('Enter the actual build number.');if(!message||message.length>1200)throw Error('Write a short update, up to 1200 characters.');if(requireReady&&!el('available').checked)throw Error('Confirm the build is available to this reporter.');return {userID:selected.userID,reference:selected.reference,version,build,message,available:el('available').checked};}
function resultText(state){return {sent:'Sent — delivery is confirmed. Repeating this build notice will not post again.',pending:'No notice has been sent for this report and build.',unconfirmed:'Delivery is uncertain. Do not send under a different build number; investigate the thread first.',rate_limited:'Discord is rate limiting delivery. Wait before retrying the identical notice.',rejected:'Discord rejected the notice. Contact the maintainer before retrying.'}[state]||'Delivery state: '+state;}
async function auth(action,body={}){const r=await fetch('/v1/'+el('platform').value+'/dashboard/auth/'+action,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body),redirect:'error'});const data=await r.json();if(!r.ok)throw Error(data.error||'Unable to sign in.');return data;}
async function authState(){const sequence=++authStateSequence;authStateReady=false;el('unlock').disabled=true;el('unlock').textContent='Checking…';try{const result=await auth('state');if(sequence!==authStateSequence)return;configured=result.configured;const label=el('platform').value==='ios'?'iOS':'Android';el('unlock').textContent=configured?'Sign in to '+label:'Set '+label+' password';el('key').autocomplete=configured?'current-password':'new-password';authStateReady=true;}catch(e){status(e.message);}finally{if(sequence===authStateSequence)el('unlock').disabled=!authStateReady;}}
el('platform').onchange=()=>{el('key').value='';history.replaceState(null,'','/dashboard/'+el('platform').value);authState();};authState();
el('login').onsubmit=e=>{e.preventDefault();run(async()=>{if(!authStateReady)throw Error('Please wait for the password check to finish.');platform=el('platform').value;const creating=!configured;const result=await auth(configured?'login':'setup',{password:el('key').value,invite:setupInvite});key=result.token;setupInvite='';configured=true;el('key').value='';el('login').hidden=true;el('desk').hidden=false;el('logout').hidden=false;el('scope').hidden=false;el('scope').textContent=platform==='ios'?'iOS workspace':'Android workspace';el('availableLabel').textContent=platform==='ios'?'I confirmed this reporter can access this build in TestFlight.':'I confirmed this reporter can download this Android release.';status(creating?(platform==='ios'?'iOS':'Android')+' password created successfully. You are signed in.':'Signed in successfully. Select a report to get started.');await loadReports();await loadCommits();});};
el('logout').onclick=()=>run(async()=>{try{await auth('logout',{token:key});}finally{lock();await authState();}});el('refresh').onclick=()=>run(()=>loadReports());el('more').onclick=()=>run(()=>loadReports(true));el('search').oninput=renderReports;
for(const id of ['version','build','message','available'])el(id).oninput=invalidate;
function showTags(data){tagSnapshot=data.tags;el('tagControls').hidden=false;el('tagStatus').value=data.status;for(const topic of ['Navigation','CarPlay','Galaxy'])el('tag'+topic).checked=data.topics.includes(topic);el('tagMessage').textContent=data.saved?'Tags saved to Discord.':data.archived?'Archived: unarchive in Discord to edit.':[data.assignee?'Assigned to '+data.assignee:'Unassigned',data.priority!=null?'Priority '+data.priority:'',data.duplicate?'Duplicate of '+data.duplicate:''].filter(Boolean).join(' · ');}
function driveStatus(message, error=false){
  const line=el('driveStatus');
  line.textContent=message;
  line.toggleAttribute('data-error',error);
}
el('logKind').onchange=()=>{el('driveURL').value='';el('driveURL').hidden=true;driveStatus('');};
function runDrive(buttonID, pending, action){
  if(!selected||busy)return;
  const report=selected,button=el(buttonID),label=button.textContent;el('logKind').disabled=true;
  button.textContent=pending;
  driveStatus(pending);
  return run(async()=>{
    try {
      await action(report,{userID:report.userID,reference:report.reference,kind:el('logKind').value});
    } catch(e) {
      if(selected===report)driveStatus(e.name==='TimeoutError'||e instanceof TypeError
        ? 'Connection interrupted. Check Discord before retrying a send.' : e.message,true);
    } finally {
      button.textContent=label;el('logKind').disabled=false;
    }
  });
}
el('driveLink').onclick=()=>runDrive('driveLink','Creating link…',async(report,body)=>{
  const {url}=await api('dashboard/drive-link',body);
  if(selected!==report)return;
  el('driveURL').value=url;
  el('driveURL').hidden=false;
  driveStatus('Link created. Copy it or send it to this thread. Expires in 24 hours.');
});
const defaultChat='';
function savedChat(){try{return localStorage.getItem('support-codex-chat')||defaultChat;}catch{return defaultChat;}}
el('codexChat').value=savedChat();
el('saveChat').onclick=()=>run(async()=>{
  const matches=el('codexChat').value.trim().match(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/gi);
  if(!el('codexChat').value.trim()){localStorage.removeItem('support-codex-chat');status('Using the default chat on this PC.');return;}
  if(matches?.length!==1)throw Error('Paste a Codex chat ID or a link containing one chat ID.');
  localStorage.setItem('support-codex-chat',matches[0]);el('codexChat').value=matches[0];status('Codex destination saved on this browser.');
});
const reviewStates={
  queued:'Queued for your Windows PC.',
  delivering:'Windows PC has the report. Waiting for Codex to accept it…',
  delivered:'Delivered to Codex.',
  failed:'Could not deliver the review. Check the destination chat and retry.',
  unconfirmed:'Delivery could not be confirmed. Check the destination chat before retrying.'
};
async function watchReview(report,job){
  while(selected===report){
    el('reviewStatus').textContent=reviewStates[job.state];
    if(!['queued','delivering'].includes(job.state))return;
    await new Promise(resolve=>setTimeout(resolve,4000));
    if(selected!==report||!key)return;
    try {
      job=await api('dashboard/review-status',{id:job.id});
    } catch {
      if(selected===report)el('reviewStatus').textContent='Status check interrupted. The review remains queued on the server.';
      return;
    }
  }
}
el('reviewCodex').onclick=()=>run(async()=>{
  const r=selected;if(!r)throw Error('Select a report first.');
  if(platform==='ios')el('reviewStatus').textContent='Queuing review…';
  try {
    const data=await api('dashboard/codex-review',{userID:r.userID,reference:r.reference,chat:savedChat()});
    if(selected!==r)return;
    if(platform==='ios'){
      void watchReview(r,data);
      return;
    }
    location.href='starpilot-review://open/'+data.ticket;
    status('Opening the local Codex review helper. Allow your browser to open it if prompted.');
  } catch(e) {
    if(selected===r)el('reviewStatus').textContent=e.message;
  }
});
el('postDrive').onclick=()=>runDrive('postDrive','Sending to Discord…',async(report,body)=>{
  const url=el('driveURL').value||(await api('dashboard/drive-link',body)).url;
  if(selected!==report)return;
  el('driveURL').value=url;
  el('driveURL').hidden=false;
  const {sent}=await api('dashboard/drive-link',{...body,send:true,token:new URL(url).pathname.split('/').pop()});
  if(selected!==report)return;
  if(!sent)throw Error('Discord did not confirm delivery. Check the support thread.');
  driveStatus('Posted in '+report.title+'. Open the Discord thread to view it.');
});
el('postControls').onclick=()=>run(async()=>{if(!selected)throw Error('Select a report first.');await api('dashboard/case-controls',{userID:selected.userID,reference:selected.reference});status('Bot controls posted to the selected thread.');});
el('loadTags').onclick=()=>run(async()=>{if(!selected)throw Error('Select a report first.');showTags(await api('dashboard/tags',{userID:selected.userID,reference:selected.reference}));});
el('saveTags').onclick=()=>run(async()=>{if(!selected||!tagSnapshot)throw Error('Load current tags first.');showTags(await api('dashboard/tags',{userID:selected.userID,reference:selected.reference,save:true,expected:tagSnapshot,status:el('tagStatus').value,topics:['Navigation','CarPlay','Galaxy'].filter(t=>el('tag'+t).checked)}));status('Tags saved. Closed threads are excluded when the app refreshes its report picker.');});
el('useCommit').onclick=()=>{if(commit){el('message').value='Includes changes: '+commit.title;invalidate();status('Draft inserted. Keep only changes relevant to the selected report.');}};
el('import').onclick=()=>run(async()=>{const text=el('oldReport').value;const user=text.match(/(?:Report from|By)\s+<@!?(\d{1,20})>/i);const refs=[...new Set(text.match(/\b[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\b/gi)||[])];if(!user||refs.length!==1)throw Error('Paste one original report with Report from <@ID> and its Reference UUID.');const data=await api('dashboard/import',{userID:user[1],reference:refs[0]});await loadReports();selectReport(data.report);el('oldReport').value='';status('Existing report verified and added.');});
el('check').onclick=()=>run(async()=>status(resultText((await api('build-notice/status',payload(false))).state)));
el('review').onclick=()=>run(async()=>{const p=payload(true);const prior=await api('build-notice/status',p);if(prior.state!=='pending'&&prior.state!=='rate_limited'){status(resultText(prior.state));return;}reviewed=JSON.stringify(p);el('previewDestination').textContent=selected.reporter+' · '+selected.title;el('preview').textContent=(platform==='ios'?'iOS':'Android')+' Build '+p.build+' ready.\n\n'+p.message;el('reviewBox').hidden=false;status('Review the destination and message, then send.');});
el('cancel').onclick=invalidate;
el('send').onclick=()=>run(async()=>{const p=payload(true);if(!reviewed||JSON.stringify(p)!==reviewed)throw Error('The message changed. Review it again.');invalidate();const result=await api('build-notice',p);status(resultText(result.state));});
</script></body></html>`;
