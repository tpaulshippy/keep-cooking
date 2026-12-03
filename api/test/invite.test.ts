// kc3 + legacy invite parsing (docs/agents/lib.mjs) — parity with the app
// parsers (iOS E2EInviteCompact.swift, Android SyncCrypto.kt, web e2e.ts).
// Uses ONLY the published dummy fixture (bytes 0x00..0x1f, never a real key).
import { describe, it, expect } from 'vitest';
import { createApp } from '../src/index';
import { MemoryStore } from '../src/store';
import { deriveAll, parseCompactInvite, parseInvite, resolveInviteBase } from '../../docs/agents/lib.mjs';

// PR #74 web e2e.test.ts fixture: syncCode is standard-base64 of 0x00..0x1f.
const CODE = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';
const HH = 'hh-demo';
const KC3 = 'kc3.AwdoaC1kZW1vAAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8A';

function b64url(bytes) {
  return Buffer.from(bytes).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function makeKc3(householdId, raw32, hint = '') {
  const hid = Buffer.from(householdId, 'utf8');
  const hintB = Buffer.from(hint, 'utf8');
  const payload = Buffer.concat([Buffer.from([0x03, hid.length]), hid, Buffer.from(raw32), Buffer.from([hintB.length]), hintB]);
  return 'kc3.' + b64url(payload);
}

describe('resolveInviteBase (hint is unauthenticated — opt-in required)', () => {
  it('prefers an explicit base over everything', () => {
    expect(resolveInviteBase('https://a.example/api', 'https://evil.example', false)).toEqual({
      base: 'https://a.example/api', source: 'explicit',
    });
  });

  it('uses the hint only with opt-in, otherwise throws naming the hint', () => {
    expect(resolveInviteBase(null, 'https://h.example/api', true)).toEqual({
      base: 'https://h.example/api', source: 'invite hint',
    });
    expect(resolveInviteBase(null, 'http://localhost:8787/api', true)).toEqual({
      base: 'http://localhost:8787/api', source: 'invite hint',
    });
    expect(() => resolveInviteBase(null, 'https://h.example/api', false)).toThrow(/h\.example/);
    expect(() => resolveInviteBase(undefined, 'https://h.example/api', undefined)).toThrow(/--use-invite-hint/);
  });

  it('rejects non-https / non-local hints even with opt-in (exported-consumer gate)', () => {
    for (const bad of [
      'http://evil.example/api', // public http
      'ftp://h.example/x', // non-HTTP scheme
      'not a url', // whitespace + not a URL
      'https://h.example/api\nINJECTED: yes', // terminal line-break injection
      "https://h.example/'", // quote (shell-unsafe)
      'https://h.example/api?x=1', // query would corrupt the enrollment URL
      'https://h.example/api#frag', // fragment would corrupt the enrollment URL
    ]) {
      expect(() => resolveInviteBase(null, bad, true), bad).toThrow();
    }
    // The refusal message is shell- and terminal-safe (no raw control chars).
    let caught = null;
    try {
      resolveInviteBase(null, 'https://h.example/\x1b[31mRED', false);
    } catch (e) {
      caught = e;
    }
    expect(caught).not.toBeNull();
    expect(caught.message).not.toMatch(/[\x00-\x1f\x7f]/);
  });

  it('falls back to the local-dev default with no hint', () => {
    expect(resolveInviteBase(null, null, false)).toEqual({
      base: 'http://127.0.0.1:8787/api', source: 'default',
    });
  });
});

describe('parseInvite (kc3 compact + legacy JSON + raw syncCode)', () => {
  it('decodes the kc3 fixture to the canonical syncCode + label', () => {
    expect(parseCompactInvite(KC3)).toEqual({ syncCode: CODE, householdId: HH });
    expect(parseInvite(KC3)).toEqual({ syncCode: CODE, householdId: HH });
    // Outer ASCII whitespace is stripped.
    expect(parseInvite(`  \t\n${KC3}\r\n `)).toEqual({ syncCode: CODE, householdId: HH });
  });

  it('the decoded syncCode enrolls and autheds end-to-end', async () => {
    const parsed = parseInvite(KC3);
    const d = await deriveAll(parsed.syncCode, parsed.householdId);
    const app = createApp(new MemoryStore(), { baseUrl: 'https://api.keepcooking.local', secret: 'test-secret' });
    const enroll = await app.request('/api/agent/enroll', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ householdHash: d.householdHash, householdId: HH, verifier: d.verifier }),
    });
    expect(enroll.status).toBe(201);
    const status = await app.request('/api/agent/status', { headers: { 'x-agent-token': d.token } });
    expect(status.status).toBe(200);
    expect((await status.json()).householdId).toBe(HH);
  });

  it('round-trips the endpoint hint, omits it when empty', () => {
    const raw = [...Array(32).keys()];
    const withHint = makeKc3(HH, raw, 'https://api.example.com');
    expect(parseInvite(withHint)).toEqual({ syncCode: CODE, householdId: HH, endpointHint: 'https://api.example.com' });
    expect(parseInvite(makeKc3(HH, raw))).toEqual({ syncCode: CODE, householdId: HH });
  });

  it('parses the legacy v2 JSON bundle', () => {
    const legacy = JSON.stringify({ v: '2', householdId: HH, syncCode: CODE, kid: 'x', hash: 'y', endpointHint: 'https://h.example' });
    expect(parseInvite(legacy)).toEqual({ syncCode: CODE, householdId: HH, endpointHint: 'https://h.example' });
    expect(parseInvite(JSON.stringify({ v: '2', householdId: HH, syncCode: CODE, kid: 'x', hash: 'y' }))).toEqual({
      syncCode: CODE, householdId: HH,
    });
  });

  it('passes a raw syncCode through with a null label', () => {
    expect(parseInvite(CODE)).toEqual({ syncCode: CODE, householdId: null });
    expect(parseInvite('correct-horse-passphrase')).toEqual({ syncCode: 'correct-horse-passphrase', householdId: null });
  });

  it('rejects bad alphabet, version, framing, and UTF-8', () => {
    for (const bad of [
      'kc3.!!!', // garbage suffix
      'kc3.', // empty suffix
      KC3 + '=', // padding rejects
      'kc3.+' + KC3.slice(5), // + rejects
      'kc3./' + KC3.slice(5), // / rejects
      'kc3.' + (KC3.charAt(4) === 'B' ? 'C' : 'B') + KC3.slice(5), // version byte corrupt
      KC3.slice(0, -1), // truncation breaks framing
      'kc3.' + KC3.slice(4, 8) + ' ' + KC3.slice(8), // interior whitespace never stripped
      '{not json', // broken JSON
      JSON.stringify({ v: '2', householdId: HH }), // missing syncCode
      JSON.stringify({ v: '1', householdId: HH, syncCode: CODE }), // wrong version
      '', // empty
    ]) {
      expect(() => parseInvite(bad), bad).toThrow('not a Keep Cooking invite code');
    }
    // Malformed UTF-8 householdId byte.
    const suffix = KC3.slice('kc3.'.length);
    const payload = Buffer.from(suffix.replace(/-/g, '+').replace(/_/g, '/'), 'base64');
    payload[2] = 0xff;
    expect(() => parseInvite('kc3.' + b64url(payload))).toThrow('not a Keep Cooking invite code');
    // Empty hid framing.
    expect(() => parseInvite(makeKc3('', [...Array(32).keys()]))).toThrow('not a Keep Cooking invite code');
  });
});
