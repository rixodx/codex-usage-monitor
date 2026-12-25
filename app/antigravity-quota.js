'use strict';
// Antigravity quota reader via the official `agy usage --json` CLI command.
const fs = require('node:fs');
const path = require('node:path');
const { spawn, execFileSync } = require('node:child_process');

const ALLOWED_INTERVALS = [0, 300, 600, 900, 1800];
const DEFAULT_INTERVAL = 600;
const AGY_INSTALL_URL = 'https://antigravity.google/docs/install?tab=cli';
const AGY_INSTALL_CMD = 'irm https://antigravity.google/cli/install.ps1 | iex';

function resolveIntervalSec(config = {}) {
  const value = Number(config?.antigravityInterval);
  return ALLOWED_INTERVALS.includes(value) ? value : DEFAULT_INTERVAL;
}

function findAgy(config = {}, env = process.env, exists = fs.existsSync) {
  if (config?.agyExe) {
    if (!exists(config.agyExe) || path.extname(config.agyExe).toLowerCase() !== '.exe') {
      throw new Error('Antigravity CLI 路径无效');
    }
    return config.agyExe;
  }
  const candidates = [env.AGY_EXE];
  if (env.LOCALAPPDATA) {
    candidates.push(path.join(env.LOCALAPPDATA, 'agy', 'bin', 'agy.exe'));
  }
  for (const folder of (env.PATH || env.Path || '').split(path.delimiter)) {
    if (folder) candidates.push(path.join(folder.replace(/^"|"$/g, ''), 'agy.exe'));
  }
  const found = candidates.find(file => file && exists(file));
  if (!found) {
    const err = new Error('找不到 Antigravity CLI；请安装 agy 或在 settings.json 设置 agyExe');
    err.code = 'AGY_NOT_FOUND';
    throw err;
  }
  return found;
}

function detectWindow(raw) {
  const w = String(raw?.window || '').toLowerCase();
  const id = String(raw?.id || '').toLowerCase();
  const name = String(raw?.name || '').toLowerCase();
  const hint = `${w} ${id} ${name}`;
  if (w === '5h' || hint.includes('5h') || hint.includes('five hour') || hint.includes('5-hour')) return '5h';
  if (w === 'weekly' || w === 'week' || hint.includes('weekly') || hint.includes('week')) return 'weekly';
  return w || 'other';
}

function normalizeBucket(raw) {
  if (!raw || typeof raw !== 'object') return null;
  const remaining = raw.remaining_fraction ?? raw.remainingFraction;
  if (remaining === null || remaining === undefined || remaining === '' || typeof remaining === 'boolean') return null;
  const num = Number(remaining);
  if (!Number.isFinite(num)) return null;
  const clamped = Math.max(0, Math.min(1, num));
  const remainingPercent = Math.round(clamped * 1000) / 10;
  const usedPercent = Math.round((1 - clamped) * 1000) / 10;

  let resetsAt = null;
  const rawReset = raw.reset_time ?? raw.resetTime;
  if (rawReset !== null && rawReset !== undefined && rawReset !== '') {
    const ms = typeof rawReset === 'number' ? rawReset * 1000 : Date.parse(String(rawReset));
    if (Number.isFinite(ms) && ms > 0) {
      resetsAt = Math.floor(ms / 1000);
    }
  }

  return {
    id: String(raw.id || ''),
    name: String(raw.name || ''),
    window: detectWindow(raw),
    usedPercent,
    remainingPercent,
    resetsAt,
    description: String(raw.description || ''),
  };
}

function shortGroupName(name) {
  const text = String(name || '').trim();
  if (/gemini/i.test(text)) return 'Gemini';
  if (/claude|gpt|3p/i.test(text)) return 'Claude/GPT';
  return text || '未命名';
}

function normalizeAntigravityUsage(payload, observedAt = new Date().toISOString()) {
  if (!payload || typeof payload !== 'object') {
    throw new Error('Antigravity 额度返回格式无效');
  }
  if (payload.status && String(payload.status).toUpperCase() !== 'SUCCESS') {
    throw new Error('Antigravity 额度查询失败（' + payload.status + '）');
  }
  const data = payload?.command?.data ?? payload?.data ?? payload;
  const rawGroups = Array.isArray(data?.groups) ? data.groups : [];
  const groups = rawGroups.map(group => {
    const name = String(group?.name || '未命名额度池');
    const rawBuckets = Array.isArray(group?.buckets) ? group.buckets : [];
    const buckets = rawBuckets.map(normalizeBucket).filter(Boolean);
    const fiveHour = buckets.find(b => b.window === '5h') || null;
    const weekly = buckets.find(b => b.window === 'weekly') || null;
    return {
      name,
      shortName: shortGroupName(name),
      description: String(group?.description || ''),
      fiveHour,
      weekly,
      buckets,
    };
  });

  let summaryText = '';
  if (groups.length === 0) {
    const rawText = String(data?.description || payload?.response || '').replace(/\s+/g, ' ').trim();
    summaryText = rawText.slice(0, 200);
  }

  return {
    enabled: true,
    source: 'live',
    observedAt,
    groups,
    summaryText,
  };
}

function normalizeProxyUrl(raw) {
  const text = String(raw || '').trim();
  if (!text) return '';
  const candidate = text.includes('://') ? text : 'http://' + text;
  let parsed;
  try {
    parsed = new URL(candidate);
  } catch {
    throw new Error('Antigravity 代理地址无效');
  }
  if (!['http:', 'https:', 'socks5:', 'socks5h:'].includes(parsed.protocol) || !parsed.hostname) {
    throw new Error('Antigravity 代理地址无效');
  }
  return candidate;
}

function parseProxyServerValue(raw) {
  const text = String(raw || '').trim();
  if (!text) return '';
  if (!text.includes('=')) {
    try { return normalizeProxyUrl(text); } catch { return ''; }
  }
  const entries = {};
  for (const part of text.split(';')) {
    const idx = part.indexOf('=');
    if (idx <= 0) continue;
    entries[part.slice(0, idx).trim().toLowerCase()] = part.slice(idx + 1).trim();
  }
  const picked = entries.https || entries.http || '';
  if (!picked) return '';
  try { return normalizeProxyUrl(picked); } catch { return ''; }
}

function readWindowsSystemProxy() {
  if (process.platform !== 'win32') return '';
  try {
    const out = execFileSync(
      'reg.exe',
      ['query', 'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings'],
      { encoding: 'utf8', timeout: 1500, windowsHide: true },
    );
    const enabled = /ProxyEnable\s+REG_DWORD\s+0x([0-9a-f]+)/i.exec(out);
    if (!enabled || parseInt(enabled[1], 16) !== 1) return '';
    const server = /ProxyServer\s+REG_SZ\s+(.+)/i.exec(out);
    if (!server) return '';
    return parseProxyServerValue(server[1]);
  } catch {
    return '';
  }
}

function buildAgyEnv(config = {}, env = process.env, readSystemProxy = readWindowsSystemProxy) {
  const nextEnv = { ...env, AGY_CLI_DISABLE_AUTO_UPDATE: 'true' };
  const explicit = normalizeProxyUrl(config?.antigravityProxy);
  if (explicit) {
    nextEnv.HTTP_PROXY = explicit;
    nextEnv.HTTPS_PROXY = explicit;
    nextEnv.http_proxy = explicit;
    nextEnv.https_proxy = explicit;
    return nextEnv;
  }
  const hasExisting = ['HTTPS_PROXY', 'https_proxy', 'HTTP_PROXY', 'http_proxy', 'ALL_PROXY', 'all_proxy']
    .some(key => Boolean(String(nextEnv[key] || '').trim()));
  if (hasExisting) return nextEnv;

  const sysProxy = readSystemProxy();
  if (sysProxy) {
    nextEnv.HTTP_PROXY = sysProxy;
    nextEnv.HTTPS_PROXY = sysProxy;
    nextEnv.http_proxy = sysProxy;
    nextEnv.https_proxy = sysProxy;
  }
  return nextEnv;
}

function runAgyUsage(executable, options = {}) {
  const timeoutMs = options.timeoutMs || 30000;
  const spawnProcess = options.spawnProcess || spawn;
  const env = options.env || process.env;
  const maxBytes = options.maxBytes || 512 * 1024;
  const onChild = options.onChild || (() => {});

  return new Promise((resolve, reject) => {
    let settled = false;
    let stdoutBytes = 0;
    let stderrBytes = 0;
    const stdoutChunks = [];
    const stderrChunks = [];

    const finish = (err, value) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      onChild(null);
      if (err) reject(err);
      else resolve(value);
    };

    let childEnv;
    try {
      childEnv = buildAgyEnv(options.config, env, options.readSystemProxy);
    } catch (error) {
      finish(error);
      return;
    }

    let child;
    try {
      child = spawnProcess(executable, ['usage', '--json'], {
        stdio: ['ignore', 'pipe', 'pipe'],
        windowsHide: true,
        env: childEnv,
      });
    } catch {
      finish(new Error('无法启动 Antigravity CLI'));
      return;
    }

    onChild(child);

    const timer = setTimeout(() => {
      try { child.kill(); } catch {}
      finish(new Error('Antigravity 额度查询超时（如需代理请在设置中填写代理地址）'));
    }, timeoutMs);

    child.on('error', () => {
      finish(new Error('无法启动 Antigravity CLI'));
    });

    child.stdout?.on('data', chunk => {
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      if (stdoutBytes < maxBytes) {
        const take = buf.subarray(0, maxBytes - stdoutBytes);
        stdoutChunks.push(take);
      }
      stdoutBytes += buf.length;
    });

    child.stderr?.on('data', chunk => {
      const buf = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk);
      if (stderrBytes < 16 * 1024) {
        stderrChunks.push(buf.subarray(0, 16 * 1024 - stderrBytes));
      }
      stderrBytes += buf.length;
    });

    child.on('close', code => {
      if (settled) return;
      const stdout = Buffer.concat(stdoutChunks).toString('utf8').trim();
      const stderr = Buffer.concat(stderrChunks).toString('utf8').trim();
      if (code !== 0) {
        const combined = (stderr + '\n' + stdout).toLowerCase();
        if (combined.includes('api key')) {
          finish(new Error('使用 API Key 登录时不支持查询账号额度'));
        } else if (
          combined.includes('not signed in') ||
          combined.includes('sign in') ||
          combined.includes('login') ||
          combined.includes('unauthorized')
        ) {
          finish(new Error('Antigravity CLI 未登录，请先运行 agy login'));
        } else {
          finish(new Error('Antigravity 额度查询失败（退出码 ' + (code ?? '未知') + '）'));
        }
        return;
      }
      if (stdoutBytes > maxBytes) {
        finish(new Error('Antigravity 额度返回数据过大'));
        return;
      }
      try {
        const parsed = JSON.parse(stdout);
        finish(null, parsed);
      } catch {
        finish(new Error('Antigravity 额度 JSON 解析失败'));
      }
    });
  });
}

class AntigravityQuotaProvider {
  constructor(onUpdate, options = {}) {
    this.onUpdate = onUpdate;
    this.resolveExe = options.resolveExe || findAgy;
    this.queryUsage = options.queryUsage || ((exe, config) => runAgyUsage(exe, { config, onChild: child => { this.activeChild = child; } }));
    this.now = options.now || (() => Date.now());
    this.snapshot = null;
    this.lastValid = null;
    this.pending = null;
    this.lastAttemptAt = 0;
    this.activeChild = null;
    this.generation = 0;
    this.stopped = false;
  }

  publish(value) {
    this.snapshot = value;
    this.onUpdate(value);
  }

  abortActive() {
    this.generation++;
    const child = this.activeChild;
    this.activeChild = null;
    this.pending = null;
    if (child) {
      try { child.kill(); } catch {}
    }
  }

  refresh(config = {}, force = false) {
    if (this.stopped) return Promise.resolve();
    if (config?.antigravityEnabled === false) {
      if (this.pending || this.activeChild) this.abortActive();
      if (!this.snapshot || this.snapshot.source !== 'disabled') {
        this.publish({ enabled: false, source: 'disabled', observedAt: null, groups: [], summaryText: '' });
      }
      return Promise.resolve();
    }
    if (this.pending) {
      if (!force) return this.pending;
      this.abortActive();
    }

    const now = this.now();
    const intervalSec = resolveIntervalSec(config);
    if (intervalSec === 0 && !force) {
      if (!this.snapshot || this.snapshot.source === 'disabled') {
        this.publish({ enabled: true, source: 'manual', observedAt: null, groups: [], summaryText: '' });
      }
      return Promise.resolve();
    }
    if (intervalSec > 0 && !force && this.lastAttemptAt > 0 && now - this.lastAttemptAt < intervalSec * 1000) {
      return Promise.resolve();
    }

    const gen = ++this.generation;
    this.lastAttemptAt = now;
    this.pending = (async () => {
      try {
        const executable = this.resolveExe(config);
        const raw = await this.queryUsage(executable, config);
        if (this.stopped || gen !== this.generation) return;
        const normalized = normalizeAntigravityUsage(raw, new Date(this.now()).toISOString());
        this.lastValid = normalized;
        this.publish(normalized);
      } catch (error) {
        if (this.stopped || gen !== this.generation) return;
        const fallback = this.lastValid || {
          enabled: true,
          source: 'unavailable',
          observedAt: null,
          groups: [],
          summaryText: '',
        };
        this.publish({
          ...fallback,
          enabled: true,
          error: error.message,
          errorCode: error.code || null,
          attemptedAt: new Date(this.now()).toISOString(),
        });
      } finally {
        if (gen === this.generation) {
          this.activeChild = null;
          this.pending = null;
        }
      }
    })();
    return this.pending;
  }

  close() {
    this.stopped = true;
    this.abortActive();
  }
}

module.exports = {
  ALLOWED_INTERVALS,
  DEFAULT_INTERVAL,
  AGY_INSTALL_URL,
  AGY_INSTALL_CMD,
  findAgy,
  normalizeProxyUrl,
  readWindowsSystemProxy,
  buildAgyEnv,
  detectWindow,
  normalizeBucket,
  normalizeAntigravityUsage,
  resolveIntervalSec,
  runAgyUsage,
  AntigravityQuotaProvider,
};
