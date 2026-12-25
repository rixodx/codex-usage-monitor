'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { LocalBackend, parseAntigravityRecord } = require('../app/backend');
const { collect, atomicWrite } = require('../app/collector');
const { filterStatistics } = require('../app/directory-stats');
const { catalog, updatePrices } = require('../app/pricing');

const now = new Date('2026-12-25T09:00:00Z');

test('parseAntigravityRecord maps uncached + cache_read into unified Codex token format', () => {
  const state = { id: 'conv-1', model: '' };
  const event = parseAntigravityRecord({
    type: 'PLANNER_RESPONSE',
    created_at: '2026-12-25T09:00:00Z',
    model: 'gemini-4-neon-high',
    input_tokens: 1000,
    cache_read_tokens: 4000,
    output_tokens: 200,
  }, state);
  assert.equal(event.source, 'antigravity');
  assert.equal(event.session_id, 'conv-1');
  assert.equal(event.model, 'gemini-4-neon-high');
  assert.equal(event.usage.input, 5000);
  assert.equal(event.usage.cached_input, 4000);
  assert.equal(event.usage.output, 200);
  assert.equal(event.usage.total, 5200);
  assert.equal(event.day, '2026-12-25');

  // CHECKPOINT without model inherits previous model
  const checkpoint = parseAntigravityRecord({
    type: 'CHECKPOINT',
    created_at: '2026-12-25T09:01:00Z',
    input_tokens: 100,
    cache_read_tokens: 200,
    output_tokens: 50,
  }, state);
  assert.equal(checkpoint.model, 'gemini-4-neon-high');
  assert.equal(checkpoint.usage.total, 350);

  // Records without token fields or zero total are skipped
  assert.equal(parseAntigravityRecord({ type: 'USER_INPUT', created_at: '2026-12-25T09:02:00Z' }, state), undefined);
  assert.equal(parseAntigravityRecord({ type: 'PLANNER_RESPONSE', created_at: '2026-12-25T09:02:00Z', input_tokens: 0, output_tokens: 0 }, state), undefined);
});

test('LocalBackend.scanAntigravity reads transcript.jsonl incrementally, ignores transcript_full.jsonl, and separates sessions', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ag-usage-'));
  const agHome = path.join(root, 'ag');
  const codexHome = path.join(root, 'codex');
  fs.mkdirSync(path.join(codexHome, 'sessions'), { recursive: true });
  const c1 = path.join(agHome, 'brain', 'conv-a', '.system_generated', 'logs');
  const c2 = path.join(agHome, 'brain', 'conv-b', '.system_generated', 'logs');
  fs.mkdirSync(c1, { recursive: true });
  fs.mkdirSync(c2, { recursive: true });

  const db = new LocalBackend(path.join(root, 'usage.sqlite'));
  t.after(() => { db.close(); fs.rmSync(root, { recursive: true, force: true }); });

  const rec = (model, inc, cc, out, ts = '2026-12-25T09:00:00Z') => JSON.stringify({
    type: 'PLANNER_RESPONSE', created_at: ts, model, input_tokens: inc, cache_read_tokens: cc, output_tokens: out,
  }) + '\n';

  fs.writeFileSync(path.join(c1, 'transcript.jsonl'), rec('gemini-4-neon-high', 1000, 0, 100));
  // Duplicate full transcript must never be scanned
  fs.writeFileSync(path.join(c1, 'transcript_full.jsonl'), rec('gemini-4-neon-high', 999999, 0, 100));
  fs.writeFileSync(path.join(c2, 'transcript.jsonl'), rec('unknown-custom-model-high', 500, 500, 50));
  // Add a Codex session to verify isolation
  fs.writeFileSync(path.join(codexHome, 'sessions', 's.jsonl'),
    '{"type":"session_meta","payload":{"id":"cx1"}}\n' +
    '{"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}\n' +
    JSON.stringify({ type: 'event_msg', timestamp: '2026-12-25T09:00:00Z', payload: {
      type: 'token_count', info: { last_token_usage: { input_tokens: 200, cached_input_tokens: 0, output_tokens: 50, total_tokens: 250 } },
    } }) + '\n');

  const prices = path.join(root, 'prices.json');
  const first = collect({ collectionDirectories: [codexHome], antigravityHomes: [agHome] }, db, prices, now);
  // Top-level remains Codex-only for backward compatibility
  assert.equal(first.total, 250);
  assert.equal(first.sessions, 1);

  assert.equal(first.views.codex.total, 250);
  assert.equal(first.views.antigravity.total, 2150);
  assert.equal(first.views.antigravity.sessions, 2);
  assert.equal(first.views.all.total, 2400);
  assert.equal(first.views.all.sessions, 3);
  // gemini-4-neon-high priced via gemini-4-neon: (1000*3 + 100*15)/1e6 = 0.0045
  assert.equal(first.views.antigravity.usd, 0.0045);
  // unknown-custom-model-high remains unpriced (1050 tokens)
  assert.equal(first.views.antigravity.unpriced, 1050);

  // Append a new line incrementally (including partial line tail)
  const extra = rec('claude-opus-5-5-medium', 1000, 1000, 100, '2026-12-25T09:05:00Z');
  fs.appendFileSync(path.join(c1, 'transcript.jsonl'), extra.slice(0, -4));
  const mid = collect({ collectionDirectories: [codexHome], antigravityHomes: [agHome] }, db, prices, now);
  assert.equal(mid.views.antigravity.total, 2150);
  fs.appendFileSync(path.join(c1, 'transcript.jsonl'), extra.slice(-4));
  const after = collect({ collectionDirectories: [codexHome], antigravityHomes: [agHome] }, db, prices, now);
  assert.equal(after.views.antigravity.total, 4250);
  // + (1000*4 + 1000*0.2 + 100*20)/1e6 = +0.0062 -> 0.0107
  assert.equal(after.views.antigravity.usd, 0.0107);
});

test('pricing normalizes thinking suffixes while keeping exact custom overrides higher priority', () => {
  const home = path.resolve('.');
  const events = [
    { codex_home: home, model: 'gemini-4-neon-high', usage: { input: 1000000, cached_input: 0, output: 0, total: 1000000 } },
    { codex_home: home, model: 'gemini-4-hydrogen-tiered-high', usage: { input: 1000000, cached_input: 0, output: 0, total: 1000000 } },
    { codex_home: home, model: 'claude-opus-5-5-medium', usage: { input: 1000000, cached_input: 0, output: 0, total: 1000000 } },
    { codex_home: home, model: 'gemini-helium-high', usage: { input: 1000000, cached_input: 1000000, output: 0, total: 1000000 } },
    { codex_home: home, model: 'gemini-helium-minimal', usage: { input: 1000000, cached_input: 0, output: 1000000, total: 2000000 } },
  ];
  const base = filterStatistics(events, catalog({}), [home]);
  // 3 + 1.5 + 4 + 0.075 + (1.5 + 7.5) = 17.575
  assert.equal(base.report.summary.usd, 17.575);
  assert.equal(base.report.summary.unpriced_tokens, 0);

  const custom = filterStatistics(events, catalog({ 'gemini-4-neon-high': [1, 0.1, 5] }), [home]);
  assert.equal(custom.report.summary.usd, 15.575);
});

test('updatePrices syncs OpenAI, Google Gemini, and Anthropic Claude pricing together', async t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ag-price-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const prices = path.join(root, 'prices.json');
  const result = await updatePrices(prices, atomicWrite, async () => Response.json({
    openai: { models: { 'gpt-6.3-astra': { cost: { input: 8, cache_read: 0.4, output: 40, cache_write: 10, tiers: [{ input: 16, cache_read: 0.8, output: 60, cache_write: 20, tier: { type: 'context', size: 272000 } }] } } } },
    google: {
      models: {
        'gemini-4-neon': { cost: { input: 2.5, cache_read: 0.125, output: 12.5 } },
        'gemini-3-pro-image': { cost: { input: 2, output: 12 } },
      },
    },
    anthropic: {
      models: {
        'claude-opus-5-5': { cost: { input: 4, cache_read: 0.2, output: 20, cache_write: 5 } },
        'claude-opus-4-5-20251101': { cost: { input: 5, cache_read: 0.5, output: 25, cache_write: 6.25 } },
      },
    },
  }));
  assert.equal(result.count, 3);
  const cache = JSON.parse(fs.readFileSync(prices + '.online.json', 'utf8'));
  assert.deepEqual(cache.models['gemini-4-neon'].standard, [2.5, 0.125, 12.5]);
  assert.deepEqual(cache.models['claude-opus-5-5'].standard, [4, 0.2, 20, 5]);
  assert.equal(cache.models['gemini-3-pro-image'], undefined);
  assert.equal(cache.models['claude-opus-4-5-20251101'], undefined);
});
