'use strict';
const http=require('node:http');
const fs=require('node:fs');
const path=require('node:path');
const {loadBase,catalog,readPrices,updatePrices}=require('./pricing');

async function startDashboard(snapshot,file,write,request=fetch) {
  let updating=false;
  let url;
  const server=http.createServer(async (req,res)=>{
    res.setHeader('Cache-Control','no-store');
    res.setHeader('Content-Security-Policy',"default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'");
    res.setHeader('Content-Type','application/json; charset=utf-8');
    if ('http://'+req.headers.host!==url || (req.headers.origin && req.headers.origin!==url))
      return res.writeHead(403).end();
    try {
      if (req.method==='GET' && req.url==='/') {
        res.setHeader('Content-Type','text/html; charset=utf-8');
        return res.end(fs.readFileSync(path.join(__dirname,'dashboard.html')));
      }
      if (req.method==='GET' && req.url==='/stats') {
        const state=snapshot();
        if (!state) return res.writeHead(503).end();
        const {models,total,usd,period,updatedAt,sessions,warnings,unpriced,ok,quota,antigravityQuota,views}=state;
        return res.end(JSON.stringify({models,total,usd,period,updatedAt,sessions,warnings,unpriced,ok,quota,antigravityQuota,views}));
      }
      if (req.url==='/prices/update' && req.method==='POST') {
        if (req.headers.origin!==url) return res.writeHead(403).end();
        if (updating) return res.writeHead(409).end();
        updating=true;
        try { return res.end(JSON.stringify(await updatePrices(file,write,request))); }
        catch { return res.writeHead(502).end(); }
        finally { updating=false; }
      }
      if (req.url==='/prices') {
        if (req.method==='GET') return res.end(JSON.stringify({...loadBase(file),custom:readPrices(file)}));
        if (req.method==='POST' && req.headers.origin===url && req.headers['content-type']==='application/json') {
          let body='';
          for await (const chunk of req) {
            body+=chunk;
            if (body.length>65536) return res.writeHead(413).end();
          }
          const custom=JSON.parse(body);
          catalog(custom);
          await write(file,custom);
          return res.end('{}');
        }
      }
      res.writeHead(404).end();
    } catch { res.writeHead(400).end(); }
  });
  await new Promise((resolve,reject)=>server.once('error',reject).listen(0,'127.0.0.1',resolve));
  url='http://127.0.0.1:'+server.address().port;
  return {url,close:()=>server.close()};
}
module.exports={startDashboard};
