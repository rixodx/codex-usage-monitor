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
  'codex-auto-review':[0,0,0,0]
};
function catalog(custom={}) {
  if (!custom || typeof custom!=='object' || Array.isArray(custom)) throw Error('价格格式错误');
  const entries=Object.entries({...defaults,...custom}).map(([model,values])=>{
    if (!/^[a-z0-9][a-z0-9._-]{0,99}$/.test(model) || !Array.isArray(values) ||
        ![3,4].includes(values.length) || !values.every(n=>typeof n==='number' && /^\d{1,6}(\.\d{1,3})?$/.test(String(n))))
      throw Error('价格需为非负数，最多三位小数');
    const [input,cached,output,write]=values;
    const entry={model,snapshot_patterns:['date'],input_usd_per_million:input,cached_input_usd_per_million:cached,
      output_usd_per_million:output,cache_write_input_usd_per_million:write};
    if (model==='gpt-6.3-astra' && !Object.hasOwn(custom,model)) {
      entry.long={input_usd_per_million:16,cached_input_usd_per_million:0.8,output_usd_per_million:60,cache_write_input_usd_per_million:20};
    }
    return entry;
  });
  return {catalog:entries, basis:'standard_api_text',catalog_as_of:'2026-12-18'};
}
function readPrices(file) {
  return fs.existsSync(file) ? JSON.parse(fs.readFileSync(file,'utf8').replace(/^\uFEFF/,'')) : {};
}
module.exports={catalog,defaults,readPrices};
