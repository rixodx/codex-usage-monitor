'use strict';
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { DatabaseSync } = require('node:sqlite');
const { homeKey } = require('./directory-stats');

const fields = ['input','cached_input','cache_write_input','output','reasoning_output','total'];
function counts(raw) {
  if (!raw) return null;
  const values = fields.map(k => raw[k+'_tokens'] ?? 0);
  if (!values.every(n => Number.isSafeInteger(n) && n >= 0)) throw Error('无效计数');
  values[5] ||= values[0]+values[3];
  return values;
}

function parseRecord(record, state) {
  const p = record.payload;
  if (record.type === 'session_meta') {
    state.id = p.id || p.session_id || state.id;
    state.model = p.model || state.model;
    if (p.forked_from_id) state.fork = Date.parse(p.timestamp || record.timestamp);
  }
  if (record.type === 'turn_context') state.model = p.model || state.model;
  if (record.type !== 'event_msg' || p?.type !== 'token_count' || !p.info) return;
  const time = Date.parse(record.timestamp);
  if (!Number.isFinite(time)) throw Error('无效时间');
  const cumulative = counts(p.info.total_token_usage);
  let delta = counts(p.info.last_token_usage);
  if (cumulative) {
    const prev = state.previous;
    if (prev && cumulative.every((v,i) => v === prev[i])) return;
    state.previous = cumulative;
    if (!delta) delta = prev && cumulative.every((v,i) => v >= prev[i])
      ? cumulative.map((v,i) => v-prev[i]) : cumulative;
  }
  if (!delta?.[5] || time < state.fork) return;
  return {
    session_id:state.id, timestamp:new Date(time).toISOString(),
    model:p.info.model || p.model || state.model || '未知模型',
    usage:Object.fromEntries(fields.map((k,i) => [k,delta[i]])),
    day:new Date(time+28800000).toISOString().slice(0,10)
  };
}

function nonNegInt(value) {
  if (value === null || value === undefined || value === '' || typeof value === 'boolean') return 0;
  const n = Number(value);
  if (!Number.isSafeInteger(n) || n < 0) throw Error('无效计数');
  return n;
}

function parseAntigravityRecord(record, state) {
  if (!record || typeof record !== 'object') return;
  if (typeof record.model === 'string' && record.model.trim()) state.model = record.model.trim();
  const hasTokenField = record.input_tokens !== undefined || record.cache_read_tokens !== undefined || record.output_tokens !== undefined;
  if (!hasTokenField) return;
  const time = Date.parse(record.created_at || record.timestamp);
  if (!Number.isFinite(time)) throw Error('无效时间');
  const uncached = nonNegInt(record.input_tokens);
  const cached = nonNegInt(record.cache_read_tokens);
  const output = nonNegInt(record.output_tokens);
  const input = uncached + cached;
  const total = input + output;
  if (!total) return;
  return {
    source: 'antigravity',
    session_id: state.id,
    timestamp: new Date(time).toISOString(),
    model: (typeof record.model === 'string' && record.model.trim()) || state.model || '未知模型',
    usage: { input, cached_input: cached, cache_write_input: 0, output, reasoning_output: 0, total },
    day: new Date(time + 28800000).toISOString().slice(0, 10),
  };
}

// Process only complete lines. Offsets are bytes, including CRLF and multi-byte UTF-8.
function readRecords(fd, size, state, emit, parserKind = 'codex') {
  let position = state.offset, pending = [];
  const block = Buffer.allocUnsafe(256*1024);
  const isAg = parserKind === 'antigravity';
  while (position < size) {
    const n = fs.readSync(fd,block,0,Math.min(size-position,block.length),position);
    if (!n) throw Error('文件正在改写');
    position += n;
    let start = 0;
    const bytes = block.subarray(0,n);
    for (let end; (end=bytes.indexOf(10,start)) !== -1; start=end+1) {
      const part=bytes.subarray(start,end);
      const line = pending.length ? Buffer.concat([...pending,part]) : part;
      pending = [];
      state.offset += line.length+1;
      if (isAg) {
        if (!line.includes('tokens') && !line.includes('"model"')) continue;
      } else {
        if (!line.includes('"token_count"') && !line.includes('"turn_context"') && !line.includes('"session_meta"')) continue;
      }
      let event;
      try {
        const parsed = JSON.parse(line.toString('utf8').replace(/^\uFEFF/,''));
        event = isAg ? parseAntigravityRecord(parsed,state) : parseRecord(parsed,state);
      }
      catch { state.invalid++; continue; }
      if (event) emit(event);
    }
    if (start < n) pending.push(Buffer.from(bytes.subarray(start)));
  }
}

function configuredHomes(config) {
  const paths=config.collectionDirectories ?? [process.env.CODEX_HOME || path.join(os.homedir(),'.codex')];
  return [...new Map(paths.map(p=>[homeKey(p),p])).values()];
}

function configuredAntigravityHomes(config = {}) {
  if (config.antigravityEnabled === false) return [];
  let candidates;
  if (Array.isArray(config.antigravityHomes)) {
    candidates = config.antigravityHomes;
  } else if (typeof config.antigravityHome === 'string' && config.antigravityHome.trim()) {
    candidates = [config.antigravityHome.trim()];
  } else {
    const primary = process.env.ANTIGRAVITY_HOME || path.join(os.homedir(), '.gemini', 'antigravity');
    const cli = path.join(os.homedir(), '.gemini', 'antigravity-cli');
    candidates = [primary, cli].filter(p => {
      try { return fs.existsSync(path.join(p, 'brain')); } catch { return false; }
    });
  }
  return [...new Map(candidates.filter(Boolean).map(p => [homeKey(p), p])).values()];
}

function antigravitySessionId(file) {
  const parts = file.split(/[\\/]+/);
  const idx = parts.lastIndexOf('brain');
  if (idx >= 0 && parts[idx + 1]) return parts[idx + 1];
  return path.basename(path.dirname(file));
}

class LocalBackend {
  constructor(file) {
    this.db = new DatabaseSync(file);
    this.db.exec('PRAGMA busy_timeout=3000; PRAGMA journal_mode=WAL;'+
      'CREATE TABLE IF NOT EXISTS files (path TEXT PRIMARY KEY, size INTEGER, modified REAL, state TEXT);'+
      'CREATE TABLE IF NOT EXISTS events (file TEXT, home TEXT, day TEXT, data TEXT);'+
      'CREATE INDEX IF NOT EXISTS by_day ON events(day); CREATE INDEX IF NOT EXISTS by_file ON events(file)');
    this.cursor = this.db.prepare('SELECT * FROM files WHERE path=?');
    this.save = this.db.prepare('INSERT OR REPLACE INTO files VALUES(?,?,?,?)');
    this.add = this.db.prepare('INSERT INTO events VALUES(?,?,?,?)');
    this.clear = this.db.prepare('DELETE FROM events WHERE file=?');
    this.query = this.db.prepare('SELECT home,data FROM events WHERE day>=? AND day<? ORDER BY rowid DESC');
  }
  update(file,home,parserKind='codex') {
    const stat = fs.statSync(file);
    const old = this.cursor.get(file);
    if (old && old.size===stat.size && old.modified===stat.mtimeMs) return JSON.parse(old.state).invalid;
    const fd=fs.openSync(file,'r');
    try {
      const saved=old && JSON.parse(old.state);
      const tail = offset => {
        const b=Buffer.alloc(Math.min(offset,256));
        fs.readSync(fd,b,0,b.length,offset-b.length);
        return require('node:crypto').createHash('sha256').update(b).digest('hex');
      };
      const append=saved && stat.size>old.size && saved.tail===tail(saved.offset);
      const defaultId = parserKind === 'antigravity' ? antigravitySessionId(file) : path.basename(file);
      const state=append ? saved : {id:defaultId,offset:0,invalid:0};
      this.db.exec('BEGIN IMMEDIATE');
      try {
        if (!append) this.clear.run(file);
        readRecords(fd,stat.size,state,event=>this.add.run(file,home,event.day,JSON.stringify(event)),parserKind);
        if (!append && old && (state.invalid || !state.offset)) throw Error('保留旧统计');
        state.tail=tail(state.offset);
        this.save.run(file,stat.size,stat.mtimeMs,JSON.stringify(state));
        this.db.exec('COMMIT');
        return state.invalid;
      } catch (e) { this.db.exec('ROLLBACK'); throw e; }
    } finally { fs.closeSync(fd); }
  }
  scan(homes) {
    let failed=0, invalid=0;
    const walk=(dir,home)=>{
      let entries;
      try { entries=fs.readdirSync(dir,{withFileTypes:true}); }
      catch (e) { if (e.code!=='ENOENT') failed++; return; }
      for (const entry of entries) {
        const file=path.join(dir,entry.name);
        if (entry.isDirectory()) walk(file,home);
        else if (entry.isFile() && /\.jsonl$/i.test(entry.name)) {
          try { invalid+=this.update(file,home,'codex'); }
          catch (e) {
            if (e.code==='ERR_SQLITE_ERROR') throw e;
            failed++;
          }
        }
      }
    };
    for (const home of homes) {
      const dirs=['sessions','archived_sessions'].map(d=>path.join(home,d));
      if (!dirs.some(d=>fs.existsSync(d))) failed++;
      for (const dir of dirs) walk(dir,home);
    }
    const warnings=[];
    if (failed) warnings.push(failed+' 个文件或目录读取失败，保留已有统计');
    if (invalid) warnings.push(invalid+' 条日志格式异常');
    return warnings;
  }
  scanAntigravity(homes) {
    let failed=0, invalid=0;
    for (const home of homes) {
      const brainDir = path.join(home, 'brain');
      let entries;
      try { entries = fs.readdirSync(brainDir, { withFileTypes: true }); }
      catch (e) { if (e.code !== 'ENOENT') failed++; continue; }
      for (const entry of entries) {
        if (!entry.isDirectory()) continue;
        // Only read transcript.jsonl; never read transcript_full.jsonl to avoid double counting.
        const file = path.join(brainDir, entry.name, '.system_generated', 'logs', 'transcript.jsonl');
        if (!fs.existsSync(file)) continue;
        try { invalid += this.update(file, home, 'antigravity'); }
        catch (e) {
          if (e.code === 'ERR_SQLITE_ERROR') throw e;
          failed++;
        }
      }
    }
    const warnings=[];
    if (failed) warnings.push(failed+' 个 Antigravity 日志读取失败，保留已有统计');
    if (invalid) warnings.push(invalid+' 条 Antigravity 日志格式异常');
    return warnings;
  }
  events({since,until},homes,source='codex') {
    const chosen=new Set(homes.map(homeKey)), seen=new Set(), events=[];
    for (const {home,data} of this.query.iterate(since,until)) {
      if (!chosen.has(homeKey(home)) || seen.has(data)) continue;
      const parsed=JSON.parse(data);
      if ((parsed.source || 'codex') !== source) continue;
      seen.add(data);
      events.push({...parsed,codex_home:home});
    }
    return events;
  }
  close() { this.db.close(); }
}
module.exports={LocalBackend,configuredHomes,configuredAntigravityHomes,parseRecord,parseAntigravityRecord};
