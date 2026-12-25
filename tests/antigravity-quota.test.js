'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const path = require('node:path');
const { EventEmitter } = require('node:events');
const { PassThrough } = require('node:stream');
const {
  findAgy,
  normalizeProxyUrl,
  buildAgyEnv,
  normalizeBucket,
  normalizeAntigravityUsage,
  resolveIntervalSec,
  runAgyUsage,
  AntigravityQuotaProvider,
} = require('../app/antigravity-quota');

const samplePayload = {
  conversation_id: '',
  status: 'SUCCESS',
  response: 'Gemini Models\tWeekly Limit Remaining\t90%\t2026-12-27T15:05:16Z\n',
  duration_seconds: 0,
  num_turns: 0,
  usage: { input_tokens: 0, output_tokens: 0, thinking_tokens: 0, cache_read_tokens: 0, total_tokens: 0 },
  command: {
    name: 'usage',
    data: {
      description: 'Within each group, models share a weekly limit and a 5-hour limit.',
      groups: [
        {
          name: 'Gemini Models',
          description: 'Models within this group: Gemini Neon, Gemini Carbon, Gemini Hydrogen',
          buckets: [
            {
              id: 'gemini-weekly',
              name: 'Weekly Limit Remaining',
              description: 'You have used some of your weekly limit.',
              window: 'weekly',
              remaining_fraction: 0.8962536454200745,
              reset_time: '2026-12-27T15:05:16Z',
            },
            {
              id: 'gemini-5h',
              name: 'Five Hour Limit Remaining',
              description: 'You have used some of your 5-hour limit.',
              window: '5h',
              remaining_fraction: 0.9014624953269958,
              reset_time: '2026-12-25T12:01:42Z',
            },
          ],
        },
        {
          name: 'Claude and GPT models',
          description: 'Models within this group: Claude Opus 5.5, Claude Sonnet 5.5',
          buckets: [
            { id: '3p-weekly', name: 'Weekly Limit Remaining', window: 'weekly', remaining_fraction: 1 },
            { id: '3p-5h', name: 'Five Hour Limit Remaining', window: '5h', remaining_fraction: 1 },
          ],
        },
      ],
    },
  },
};

test('normalizes real agy usage --json payload with multiple pools and missing reset_time', () => {
  const result = normalizeAntigravityUsage(samplePayload, '2026-12-25T09:15:00.000Z');
  assert.equal(result.enabled, true);
  assert.equal(result.source, 'live');
  assert.equal(result.observedAt, '2026-12-25T09:15:00.000Z');
  assert.equal(result.groups.length, 2);

  const gemini = result.groups[0];
  assert.equal(gemini.shortName, 'Gemini');
  assert.equal(gemini.fiveHour.remainingPercent, 90.1);
  assert.equal(gemini.fiveHour.usedPercent, 9.9);
  assert.equal(gemini.fiveHour.resetsAt, Math.floor(Date.parse('2026-12-25T12:01:42Z') / 1000));
  assert.equal(gemini.weekly.remainingPercent, 89.6);
  assert.equal(gemini.weekly.usedPercent, 10.4);
  assert.equal(gemini.weekly.resetsAt, Math.floor(Date.parse('2026-12-27T15:05:16Z') / 1000));

  const thirdParty = result.groups[1];
  assert.equal(thirdParty.shortName, 'Claude/GPT');
  assert.equal(thirdParty.fiveHour.remainingPercent, 100);
  assert.equal(thirdParty.fiveHour.usedPercent, 0);
  assert.equal(thirdParty.fiveHour.resetsAt, null);
  assert.equal(thirdParty.weekly.remainingPercent, 100);
  assert.equal(thirdParty.weekly.resetsAt, null);
});

test('treats epoch placeholder reset_time as null and clamps remaining_fraction', () => {
  const b1 = normalizeBucket({ id: 'x-5h', window: '5h', remaining_fraction: 1, reset_time: '1970-01-01T00:00:00Z' });
  assert.equal(b1.resetsAt, null);
  assert.equal(b1.usedPercent, 0);

  const b2 = normalizeBucket({ id: 'x-5h', window: '5h', remaining_fraction: 1.5 });
  assert.equal(b2.remainingPercent, 100);
  assert.equal(b2.usedPercent, 0);

  const b3 = normalizeBucket({ id: 'x-weekly', window: 'weekly', remaining_fraction: -0.2 });
  assert.equal(b3.remainingPercent, 0);
  assert.equal(b3.usedPercent, 100);
});

test('rejects missing or invalid remaining_fraction and non-SUCCESS status', () => {
  assert.equal(normalizeBucket({ id: 'a', window: '5h', remaining_fraction: null }), null);
  assert.equal(normalizeBucket({ id: 'a', window: '5h', remaining_fraction: '' }), null);
  assert.equal(normalizeBucket({ id: 'a', window: '5h', remaining_fraction: true }), null);
  assert.equal(normalizeBucket({ id: 'a', window: '5h', remaining_fraction: 'NaN' }), null);
  assert.throws(() => normalizeAntigravityUsage({ status: 'ERROR' }), /查询失败/);
  assert.throws(() => normalizeAntigravityUsage(null), /格式无效/);
});

test('falls back to summaryText when groups array is empty', () => {
  const result = normalizeAntigravityUsage({
    status: 'SUCCESS',
    command: { name: 'usage', data: { description: 'Gemini Teams Quota summary', groups: [] } },
  });
  assert.equal(result.groups.length, 0);
  assert.equal(result.summaryText, 'Gemini Teams Quota summary');
});

test('resolveIntervalSec defaults to 600 and honors allowed values including 0', () => {
  assert.equal(resolveIntervalSec({}), 600);
  assert.equal(resolveIntervalSec({ antigravityInterval: 42 }), 600);
  assert.equal(resolveIntervalSec({ antigravityInterval: 0 }), 0);
  assert.equal(resolveIntervalSec({ antigravityInterval: 300 }), 300);
  assert.equal(resolveIntervalSec({ antigravityInterval: 1800 }), 1800);
});

test('findAgy prefers explicit agyExe, then LOCALAPPDATA, then PATH', () => {
  const localExe = path.join('C:\\Users\\demo\\AppData\\Local', 'agy', 'bin', 'agy.exe');
  const pathExe = path.join('C:\\tools', 'agy.exe');
  assert.throws(() => findAgy({ agyExe: 'C:\\missing\\agy.exe' }, {}, () => false), /路径无效/);
  assert.throws(() => findAgy({ agyExe: 'C:\\tools\\agy.cmd' }, {}, () => true), /路径无效/);
  assert.equal(findAgy({ agyExe: 'C:\\custom\\agy.exe' }, {}, f => f === 'C:\\custom\\agy.exe'), 'C:\\custom\\agy.exe');
  assert.equal(
    findAgy({}, { LOCALAPPDATA: 'C:\\Users\\demo\\AppData\\Local', PATH: 'C:\\tools' }, f => f === localExe || f === pathExe),
    localExe,
  );
  assert.equal(
    findAgy({}, { LOCALAPPDATA: 'C:\\Users\\demo\\AppData\\Local', PATH: 'C:\\tools' }, f => f === pathExe),
    pathExe,
  );
  assert.throws(() => findAgy({}, {}, () => false), err => err.code === 'AGY_NOT_FOUND' && /找不到 Antigravity CLI/.test(err.message));
});

test('provider honors interval throttling, force refresh, manual mode, and disabled mode', async () => {
  let clock = 1000000;
  let calls = 0;
  const updates = [];
  const provider = new AntigravityQuotaProvider(value => updates.push(value), {
    now: () => clock,
    resolveExe: () => 'fake-agy.exe',
    queryUsage: async () => { calls++; return samplePayload; },
  });

  // Disabled mode never queries
  await provider.refresh({ antigravityEnabled: false });
  assert.equal(calls, 0);
  assert.equal(provider.snapshot.source, 'disabled');

  // Manual mode publishes waiting state without querying
  await provider.refresh({ antigravityEnabled: true, antigravityInterval: 0 });
  assert.equal(calls, 0);
  assert.equal(provider.snapshot.source, 'manual');

  // Force refresh queries even in manual mode
  await provider.refresh({ antigravityEnabled: true, antigravityInterval: 0 }, true);
  assert.equal(calls, 1);
  assert.equal(provider.snapshot.source, 'live');

  // Timed interval throttles until interval elapsed
  await provider.refresh({ antigravityEnabled: true, antigravityInterval: 600 });
  assert.equal(calls, 1);
  clock += 600 * 1000;
  await provider.refresh({ antigravityEnabled: true, antigravityInterval: 600 });
  assert.equal(calls, 2);

  // Force bypasses throttle
  await provider.refresh({ antigravityEnabled: true, antigravityInterval: 600 }, true);
  assert.equal(calls, 3);
  provider.close();
});

test('provider preserves previous valid snapshot when subsequent refresh fails', async () => {
  let shouldFail = false;
  let clock = 2000000;
  const provider = new AntigravityQuotaProvider(() => {}, {
    now: () => clock,
    resolveExe: () => 'fake-agy.exe',
    queryUsage: async () => {
      if (shouldFail) throw new Error('network down');
      return samplePayload;
    },
  });

  await provider.refresh({ antigravityInterval: 600 });
  assert.equal(provider.snapshot.groups.length, 2);
  const firstObservedAt = provider.snapshot.observedAt;

  shouldFail = true;
  clock += 601 * 1000;
  await provider.refresh({ antigravityInterval: 600 });
  assert.equal(provider.snapshot.source, 'live');
  assert.equal(provider.snapshot.observedAt, firstObservedAt);
  assert.equal(provider.snapshot.groups.length, 2);
  assert.equal(provider.snapshot.error, 'network down');
  provider.close();
});

test('runAgyUsage parses JSON, disables auto-update, maps auth errors, and times out cleanly', async () => {
  let capturedArgs, capturedEnv;
  const result = await runAgyUsage('agy.exe', {
    spawnProcess: (_exe, args, opts) => {
      capturedArgs = args;
      capturedEnv = opts.env;
      const child = new EventEmitter();
      child.stdout = new PassThrough();
      child.stderr = new PassThrough();
      child.kill = () => {};
      setImmediate(() => {
        child.stdout.end(JSON.stringify(samplePayload));
        child.emit('close', 0);
      });
      return child;
    },
  });
  assert.deepEqual(capturedArgs, ['usage', '--json']);
  assert.equal(capturedEnv.AGY_CLI_DISABLE_AUTO_UPDATE, 'true');
  assert.equal(result.status, 'SUCCESS');

  await assert.rejects(runAgyUsage('agy.exe', {
    spawnProcess: () => {
      const child = new EventEmitter();
      child.stdout = new PassThrough();
      child.stderr = new PassThrough();
      child.kill = () => {};
      setImmediate(() => {
        child.stderr.end('Error: Not signed in');
        child.emit('close', 1);
      });
      return child;
    },
  }), /未登录/);

  let killed = false;
  await assert.rejects(runAgyUsage('agy.exe', {
    timeoutMs: 20,
    spawnProcess: () => {
      const child = new EventEmitter();
      child.stdout = new PassThrough();
      child.stderr = new PassThrough();
      child.kill = () => { killed = true; };
      return child;
    },
  }), /超时.*代理/);
  assert.equal(killed, true);
});

test('normalizeProxyUrl validates protocols and prepends http:// when omitted', () => {
  assert.equal(normalizeProxyUrl(''), '');
  assert.equal(normalizeProxyUrl('  '), '');
  assert.equal(normalizeProxyUrl('127.0.0.1:11223'), 'http://127.0.0.1:11223');
  assert.equal(normalizeProxyUrl('https://127.0.0.1:7890'), 'https://127.0.0.1:7890');
  assert.equal(normalizeProxyUrl('socks5://127.0.0.1:1080'), 'socks5://127.0.0.1:1080');
  assert.throws(() => normalizeProxyUrl('ftp://127.0.0.1:21'), /代理地址无效/);
  assert.throws(() => normalizeProxyUrl('not a url :::'), /代理地址无效/);
});

test('buildAgyEnv prioritizes explicit proxy, preserves process proxy, then falls back to system proxy', () => {
  const explicit = buildAgyEnv(
    { antigravityProxy: '127.0.0.1:11223' },
    { HTTPS_PROXY: 'http://127.0.0.1:9999' },
    () => 'http://127.0.0.1:8888',
  );
  assert.equal(explicit.AGY_CLI_DISABLE_AUTO_UPDATE, 'true');
  assert.equal(explicit.HTTPS_PROXY, 'http://127.0.0.1:11223');
  assert.equal(explicit.HTTP_PROXY, 'http://127.0.0.1:11223');

  const preserved = buildAgyEnv(
    {},
    { HTTPS_PROXY: 'http://127.0.0.1:9999' },
    () => 'http://127.0.0.1:8888',
  );
  assert.equal(preserved.HTTPS_PROXY, 'http://127.0.0.1:9999');

  const fallback = buildAgyEnv({}, {}, () => 'http://127.0.0.1:8888');
  assert.equal(fallback.HTTPS_PROXY, 'http://127.0.0.1:8888');
  assert.equal(fallback.HTTP_PROXY, 'http://127.0.0.1:8888');

  const none = buildAgyEnv({}, {}, () => '');
  assert.equal(none.AGY_CLI_DISABLE_AUTO_UPDATE, 'true');
  assert.equal(none.HTTPS_PROXY, undefined);
});

test('provider forwards config including antigravityProxy to queryUsage', async () => {
  let seenConfig = null;
  const provider = new AntigravityQuotaProvider(() => {}, {
    resolveExe: () => 'fake-agy.exe',
    queryUsage: async (_exe, cfg) => { seenConfig = cfg; return samplePayload; },
  });
  const cfg = { antigravityEnabled: true, antigravityInterval: 600, antigravityProxy: 'http://127.0.0.1:11223' };
  await provider.refresh(cfg);
  assert.equal(seenConfig.antigravityProxy, 'http://127.0.0.1:11223');
  provider.close();
});

test('force refresh supersedes an in-flight query and ignores stale results', async () => {
  let resolveFirst;
  let callCount = 0;
  const updates = [];
  const provider = new AntigravityQuotaProvider(value => updates.push(value), {
    resolveExe: () => 'fake-agy.exe',
    queryUsage: async (_exe, cfg) => {
      callCount++;
      if (callCount === 1) {
        return new Promise((resolve) => { resolveFirst = resolve; });
      }
      assert.equal(cfg.antigravityProxy, 'http://127.0.0.1:11223');
      return samplePayload;
    },
  });

  const firstPromise = provider.refresh({ antigravityEnabled: true, antigravityInterval: 600 });
  const secondPromise = provider.refresh({ antigravityEnabled: true, antigravityInterval: 600, antigravityProxy: 'http://127.0.0.1:11223' }, true);
  await secondPromise;

  assert.equal(callCount, 2);
  assert.equal(provider.snapshot.source, 'live');
  assert.equal(provider.snapshot.groups.length, 2);

  // Late result from superseded first request must be ignored
  resolveFirst({ status: 'ERROR' });
  await firstPromise;
  assert.equal(provider.snapshot.source, 'live');
  assert.equal(provider.snapshot.error, undefined);

  // Disabling while a query is in flight must suppress late completion
  let resolveThird;
  provider.queryUsage = () => new Promise(resolve => { resolveThird = resolve; });
  const thirdPromise = provider.refresh({ antigravityEnabled: true, antigravityInterval: 600 }, true);
  await provider.refresh({ antigravityEnabled: false });
  assert.equal(provider.snapshot.source, 'disabled');
  resolveThird(samplePayload);
  await thirdPromise;
  assert.equal(provider.snapshot.source, 'disabled');
  provider.close();
});

test('provider exposes AGY_NOT_FOUND errorCode when CLI is missing', async () => {
  const provider = new AntigravityQuotaProvider(() => {}, {
    resolveExe: () => { const e = new Error('找不到 Antigravity CLI'); e.code = 'AGY_NOT_FOUND'; throw e; },
  });
  await provider.refresh({ antigravityEnabled: true, antigravityInterval: 600 });
  assert.equal(provider.snapshot.errorCode, 'AGY_NOT_FOUND');
  provider.close();
});
