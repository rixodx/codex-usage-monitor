'use strict';
const fs=require('node:fs');
const defaults={
  'gpt-6.3-astra':[8,0.4,40,10],
  'gpt-6.2-astra':[8,0.4,40,10],
  'gpt-6.2-sol':[2,0.1,10,2.5],
  'gpt-6.1-sol':[2,0.1,10,2.5],
  'gpt-6-astra':[10,1,50,12.5],
  'gpt-6-sol':[2,0.2,10,2.5],
  'gpt-6-luna':[0.1,0.01,0.5,0.125],
  'gpt-5.6-sol':[5,0.5,30,6.25],
  'gpt-5.6-terra':[2,0.2,12,2.5],
  'gpt-5.6-luna':[0.2,0.02,1.2,0.25],
  'gpt-5.5':[5,0.5,30],
  'gpt-5.4-mini':[0.75,0.075,4.5],
  'gpt-5.4':[2.5,0.25,15],
  'gpt-5.3-codex':[1.75,0.175,14],
  'gpt-5.2-codex':[1.75,0.175,14],
  'codex-auto-review':[0,0,0,0],
  'gemini-4-neon':[3,0.15,15],
  'gemini-4-carbon':[4,0.2,20],
  'gemini-4-hydrogen':[1.5,0.075,7.5],
  'gemini-helium':[1.5,0.075,7.5],
  'gemini-4-helium':[1.5,0.075,7.5],
  'gemini-4-argon':[4,0.2,20],
  'gemini-3.1-pro-preview':[2,0.2,12],
  'gemini-3-flash-preview':[0.5,0.05,3],
  'gemini-2.5-pro':[1.5,0.15,7.5],
  'gemini-2.5-flash':[0.3,0.03,2.5],
  'claude-opus-5-5':[4,0.2,20,5],
  'claude-sonnet-5-5':[2,0.1,10,2.5],
  'claude-opus-5-6':[4,0.2,20,5],
  'claude-sonnet-5-6':[2,0.1,10,2.5]
};
const builtin={defaults,long:{'gpt-6.3-astra':[16,0.8,60,20]},date:'2026-12-18'};
const validModel=name=>/^[a-z0-9][a-z0-9._-]{0,99}$/.test(name);
const validRate=n=>typeof n==='number' && /^\d{1,6}(\.\d{1,3})?$/.test(String(n));
function validRow(row) {
  return Array.isArray(row) && [3,4].includes(row.length) && row.every(validRate);
}
function rates([input,cached,output,write]) {
  return {input_usd_per_million:input,cached_input_usd_per_million:cached,
    output_usd_per_million:output,cache_write_input_usd_per_million:write};
}
function catalog(custom={},base=builtin) {
  if (!custom || typeof custom!=='object' || Array.isArray(custom)) throw Error('价格格式错误');
  const entries=Object.entries({...base.defaults,...custom}).map(([model,values])=>{
    if (!validModel(model) || !validRow(values)) throw Error('价格需为非负数，最多三位小数');
    const entry={model,snapshot_patterns:['date'],...rates(values)};
    if (base.long[model] && !Object.hasOwn(custom,model)) entry.long=rates(base.long[model]);
    return entry;
  });
  return {catalog:entries,basis:'standard_api_text',catalog_as_of:base.date};
}
function readPrices(file) {
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file,'utf8').replace(/^\uFEFF/,'')) : {};
}
const cachePath=file=>file+'.online.json';
function loadBase(file) {
  try {
    const data=readPrices(cachePath(file));
    if (!data.updatedAt) return builtin;
    const date=new Date(data.updatedAt).toLocaleDateString('sv-SE',{timeZone:'Asia/Shanghai'});
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) throw Error();
    const base={defaults:{...defaults},long:{...builtin.long},date,updatedAt:data.updatedAt};
    for (const [name,{standard,long}] of Object.entries(data.models)) {
      if (!validModel(name) || !validRow(standard) || (long && !validRow(long))) throw Error();
      base.defaults[name]=standard;
      if (long) base.long[name]=long;
    }
    return base;
  } catch { return {...builtin,warning:'联网价格缓存无效，已使用内置价格'}; }
}
function onlineRow(cost) {
  if (!cost) return;
  const row=[cost.input,cost.cache_read,cost.output];
  if (cost.cache_write!=null) row.push(cost.cache_write);
  if (validRow(row) && row[0]>0 && row[2]>0) return row;
}
async function updatePrices(file,write,request=fetch) {
  const response=await request('https://models.dev/api.json',{signal:AbortSignal.timeout(20000),redirect:'error'});
  if (!response.ok) throw Error('HTTP '+response.status);
  const payload=await response.json();
  const source=payload?.openai?.models;
  const previous=loadBase(file);
  const models={};
  let changed=0;
  for (const [name,model] of Object.entries(source||{})) {
    if (!/^gpt-\d/.test(name) || !validModel(name) || /-\d{4}-\d{2}-\d{2}$/.test(name)) continue;
    const cost=model?.cost;
    const standard=onlineRow(cost);
    if (!standard || standard.length<(previous.defaults[name]?.length||0)) continue;
    const tiers=cost.tiers||[];
    const long=onlineRow(tiers[0]);
    // Only the 272k context threshold is supported by the estimator.
    if (tiers.length || previous.long[name] || cost.context_over_200k) {
      if (tiers.length!==1 || tiers[0]?.tier?.type!=='context' || tiers[0].tier.size!==272000 ||
          !long || long.length!==standard.length) continue;
    }
    models[name]={standard,long};
    if (JSON.stringify([standard,long])!==JSON.stringify([previous.defaults[name],previous.long[name]])) changed++;
  }
  const extraProviders=[
    [payload?.google?.models,/^gemini-/],
    [payload?.anthropic?.models,/^claude-/],
  ];
  for (const [providerModels,pattern] of extraProviders) {
    for (const [name,model] of Object.entries(providerModels||{})) {
      if (!pattern.test(name) || !validModel(name) || /-\d{8}$|-\d{4}-\d{2}-\d{2}$|tts|image|live|translate/i.test(name)) continue;
      const cost=model?.cost;
      if (cost?.cache_read==null) continue;
      const standard=onlineRow(cost);
      if (!standard || standard.length<(previous.defaults[name]?.length||0)) continue;
      models[name]={standard};
      if (JSON.stringify([standard,undefined])!==JSON.stringify([previous.defaults[name],previous.long[name]])) changed++;
    }
  }
  const count=Object.keys(models).length;
  if (!count) throw Error('没有可用的模型价格');
  const old=previous.updatedAt ? readPrices(cachePath(file)).models : {};
  await write(cachePath(file),{updatedAt:new Date().toISOString(),models:{...old,...models}});
  return {count,changed};
}
module.exports={catalog,defaults,readPrices,loadBase,updatePrices};
