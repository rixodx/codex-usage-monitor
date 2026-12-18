'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const os=require('node:os');
const {LocalBackend}=require('../app/backend');
const {collect,atomicWrite}=require('../app/collector');
const {startDashboard}=require('../app/dashboard');
const {filterStatistics}=require('../app/directory-stats');
const {catalog}=require('../app/pricing');

const date=new Date('2026-12-18T00:00:00Z');
const header='{"type":"session_meta","payload":{"id":"abc"}}\n{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}\n';
function line(n,sec=0) {
  return JSON.stringify({type:'event_msg',timestamp:new Date(+date+sec*1000),payload:{
    type:'token_count',info:{total_token_usage:{input_tokens:n,output_tokens:10,total_tokens:n+10}}
  }})+'\n';
}
function fixture(t){
  const home=fs.mkdtempSync(path.join(os.tmpdir(),'usage-'));
  fs.mkdirSync(path.join(home,'sessions'));
  const db=new LocalBackend(path.join(home,'usage.sqlite'));
  t.after(()=>{db.close();fs.rmSync(home,{recursive:true,force:true});});
  const file=path.join(home,'sessions','test.jsonl'), prices=path.join(home,'prices.json');
  const run=(opts={})=>collect({collectionDirectories:[home],...opts},db,prices,date);
  return {home,file,prices,run};
}
test('incremental scan handles incomplete records, repeat snapshots and rewrites',t=>{
  const {file,run}=fixture(t);
  fs.writeFileSync(file,header+line(100)+line(100,1)+line(300,2).slice(0,-3));
  assert.equal(run().total,110);
  fs.appendFileSync(file,line(300,2).slice(-3));
  assert.equal(run().total,310);
  assert.equal(run().total,310);
  fs.writeFileSync(file,header+line(100)+line(100,1)+line(400,2));
  fs.utimesSync(file,date,date);
  assert.equal(run().total,410);
  fs.writeFileSync(file,header+line(200));
  assert.equal(run().total,210);
  assert.equal(run({collectionHomes:[]}).total,0);
});
test('archive copies deduplicate and corrupt files do not block other sessions',t=>{
  const {file,home,run}=fixture(t);
  fs.writeFileSync(file,header+line(100));
  assert.equal(run().total,110);
  fs.mkdirSync(path.join(home,'archived_sessions'));
  fs.copyFileSync(file,path.join(home,'archived_sessions','copy.jsonl'));
  fs.writeFileSync(file,'{"token_count": broken\n');
  fs.writeFileSync(file+'2.jsonl',header.replace('abc','def')+line(200));
  const result=run();
  assert.equal(result.total,320);
  assert.equal(result.sessions,2);
  assert.ok(result.warnings.length);
});
test('Shanghai boundary, last usage and cached tokens',t=>{
  const {file,run}=fixture(t);
  fs.writeFileSync(file,header+line(100,-28801)+JSON.stringify({type:'event_msg',timestamp:date,
    payload:{type:'token_count',info:{last_token_usage:{input_tokens:100,cached_input_tokens:50,output_tokens:10,reasoning_output_tokens:5}}}})+'\n');
  const result=run();
  assert.equal(result.total,110);
  assert.equal(result.usd,0.00082);
  assert.equal(result.unpriced,0);
});
test('Astra long rate applies to whole requests only above 272k, custom rate wins',()=>{
  const home=path.resolve('.');
  const calc=(input,custom)=>filterStatistics([{codex_home:home,model:'gpt-6.3-astra',
    usage:{input,total:input}}],catalog(custom),[home]).report.summary.usd;
  assert.equal(calc(272000),2.176);
  assert.equal(calc(272001),4.352016);
  assert.equal(calc(272001,{'gpt-6.3-astra':[1,1,1]}),0.272001);
});
test('local dashboard restricts writes and applies edited prices to existing usage',async t=>{
  const {file,prices,run}=fixture(t);
  fs.writeFileSync(file,header+line(100));
  const server=await startDashboard(run,prices,atomicWrite);
  t.after(()=>server.close());
  const {url}=server;
  assert.match(await (await fetch(url)).text(),/模型定价/);
  const post=(origin,data)=>fetch(url+'/prices',{method:'POST',headers:{origin,'Content-Type':'application/json'},body:JSON.stringify(data)});
  assert.equal((await post('https://example.com',{})).status,403);
  assert.equal((await post(url,{bad:[-1,1,1]})).status,400);
  assert.equal((await post(url,{'gpt-6.3-astra':[1,1,1]})).status,200);
  assert.equal((await (await fetch(url+'/stats')).json()).usd,0.00011);
});

test('price sync requires a local click, keeps overrides and survives network and data errors',async t=>{
  const {file,prices,run}=fixture(t);
  fs.writeFileSync(file,header+line(100));
  const model='gpt-6.3-astra';
  const tier={input:18,cache_read:1,output:60,cache_write:22,tier:{type:'context',size:272000}};
  const cost={input:9,cache_read:0.5,output:50,cache_write:11,tiers:[tier]};
  let calls=0;
  const server=await startDashboard(run,prices,atomicWrite,async endpoint=>{
    assert.equal(endpoint,'https://models.dev/api.json');
    calls++;
    if(calls===2) throw Error('offline');
    return Response.json({openai:{models:{[model]:{cost}}}});
  });
  t.after(()=>server.close());
  const {url}=server;
  const update=origin=>fetch(url+'/prices/update',{method:'POST',headers:{origin}});
  const get=async()=> (await fetch(url+'/prices')).json();
  const html=await (await fetch(url)).text();
  assert.match(html,/联网更新价格/);
  new Function(html.split('<script>')[1].split('</script>')[0]);
  assert.equal((await get()).defaults[model][0],8);
  assert.equal((await update('https://example.org')).status,403);
  assert.equal(calls,0);
  await atomicWrite(prices,{[model]:[1,1,1]});
  assert.deepEqual(await (await update(url)).json(),{count:1,changed:1});
  assert.equal(run().usd,0.00011);
  const synced=await get();
  assert.deepEqual(synced.long[model],[18,1,60,22]);
  assert.equal(synced.defaults[model][0],9);
  assert.equal((await update(url)).status,502);
  cost.input=-1;
  assert.equal((await update(url)).status,502);
  assert.deepEqual(await get(),synced);
  await atomicWrite(prices,{});
  assert.equal(run().usd,0.0014);
});
