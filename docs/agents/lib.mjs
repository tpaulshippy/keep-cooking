// Keep Cooking key-only agent client — dependency-free (WebCrypto only).
// Works in Node 18+, browsers, and Workers. No npm packages, no secrets on
// disk: the syncCode is passed in by the caller (env var, Keychain, prompt)
// and never logged or persisted by this module.
//
// KDF (locked, must match api/src/*.ts + api/test/agent.test.ts vectors):
//   kid           = base64url(SHA256(syncCode UTF-8))[:12]
//   householdHash = hex(SHA256("smidgen-hh-v1" || syncCode || householdId))
//   dataKey       = HKDF-SHA256(IKM: syncCode, salt: "smidgen-sync-v1",
//                   info: "smidgen-sync-v1/hh:<householdId>/kid:<kid>", L: 32)
//   agentToken    = base64url(HKDF-SHA256(IKM: syncCode, salt: "smidgen-agent-v1",
//                   info: "smidgen-agent-v1/hh:<householdId>/kid:<kid>", L: 32))
//   verifier      = hex(SHA256(raw agent-token bytes))
//
// Wire encodings: envelope nonce/ciphertext are STANDARD base64 with padding
// (server schema requires it); kid/token are base64url without padding.
//
// AGENT TIMESTAMP RULE (app interop): agent-sealed envelopes MUST use a
// whole-SECOND updatedAt (ms=000, wire `...T..:..:.000Z`). The two apps
// disagree on nonzero-millis envelopes — iOS `e2eHeaderAD` binds whole
// MILLISECONDS (SyncCrypto.swift) while Android `canonicalE2EMillis` floors
// to whole SECONDS (SyncCrypto.kt), so a nonzero-ms envelope sealed by one
// side fails AD authentication on the other (and Android's pull has no
// per-envelope error handling, so one bad envelope blocks the household).
// Flooring to whole seconds in the agent makes both formulas agree
// (floor(ms) == ms when ms=000), so agent envelopes open on BOTH current
// implementations. Do NOT touch apps/ to "fix" this here — the app-side gap
// is out of scope; the agent just never emits fractional seconds.
//
// SAME-SECOND TIES: the server keeps the earlier envelope when two seals of
// one entity share a timestamp (LWW on strictly-greater updatedAt), so two
// rapid seals inside one second would silently drop the second. To prevent
// that, encryptEnvelope bumps a floored value that is not ahead of the
// previous seal forward to the next whole second (module-level lastMillis) —
// rapid seals are whole-second AND strictly increasing, so both land.

const enc = new TextEncoder();
const dec = new TextDecoder();

export function bytesToB64(bytes) {
  let s = '';
  const arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  for (let i = 0; i < arr.length; i += 0x8000) {
    s += String.fromCharCode.apply(null, arr.subarray(i, i + 0x8000));
  }
  return btoa(s);
}

export function b64ToBytes(s) {
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export function bytesToB64Url(bytes) {
  return bytesToB64(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function bytesToHex(bytes) {
  return [...new Uint8Array(bytes)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** Compact invite prefix (PR #74 transport): `kc3.<base64url-nopad(payload)>`. */
export const INVITE_COMPACT_PREFIX = 'kc3.';
const INVITE_COMPACT_VERSION = 0x03;

/** Strict suffix alphabet: base64url, no padding. `+`, `/`, `=` reject. */
const INVITE_COMPACT_ALPHABET = /^[A-Za-z0-9\-_]+$/;

/** Parsers strip OUTER ASCII whitespace only (space, \t, \n, \r, \f, \v).
 * Interior or non-ASCII whitespace is never stripped: it fails the strict
 * alphabet above and the code is rejected — same rule as iOS
 * (E2EInviteCompact.swift), Android (SyncCrypto.kt), and web (e2e.ts). */
const OUTER_ASCII_WHITESPACE = /^[\t\n\f\r \v]+|[\t\n\f\r \v]+$/g;

function notInvite() {
  return new Error('That text is not a Keep Cooking invite code.');
}

/**
 * Decode a compact `kc3.` invite into `{syncCode, householdId,
 * endpointHint?}`. Payload bytes are `u8 version 0x03 || u8 hidLen || hid
 * UTF-8 || 32 raw sync bytes || u8 hintLen || hint UTF-8`. kid/hash are NOT
 * carried — callers recompute them via deriveAll(syncCode, householdId),
 * exactly like the apps (which accept only through their verify gates).
 * The returned syncCode is canonical standard-base64 (padded), so it feeds
 * deriveAll directly. Throws on any structural failure.
 */
export function parseCompactInvite(text) {
  const trimmed = String(text).replace(OUTER_ASCII_WHITESPACE, '');
  if (!trimmed.startsWith(INVITE_COMPACT_PREFIX)) throw notInvite();
  const suffix = trimmed.slice(INVITE_COMPACT_PREFIX.length);
  if (!INVITE_COMPACT_ALPHABET.test(suffix)) throw notInvite();
  let payload;
  try {
    const std = suffix.replace(/-/g, '+').replace(/_/g, '/');
    payload = b64ToBytes(std + '='.repeat((4 - (std.length % 4)) % 4));
  } catch {
    throw notInvite();
  }
  if (payload.length < 1 + 1 + 1 + 32 + 1 || payload[0] !== INVITE_COMPACT_VERSION) throw notInvite();
  const hidLen = payload[1];
  if (hidLen === 0 || payload.length < 1 + 1 + hidLen + 32 + 1) throw notInvite();
  let o = 2;
  const hidBytes = payload.slice(o, o + hidLen); o += hidLen;
  const rawSync = payload.slice(o, o + 32); o += 32;
  const hintLen = payload[o++];
  if (payload.length !== o + hintLen) throw notInvite();
  const fatal = new TextDecoder('utf-8', { fatal: true });
  let householdId;
  let hint;
  try {
    householdId = fatal.decode(hidBytes);
    hint = fatal.decode(payload.slice(o, o + hintLen));
  } catch {
    throw notInvite();
  }
  if (!householdId) throw notInvite();
  const out = { syncCode: bytesToB64(rawSync), householdId };
  if (hint) out.endpointHint = hint;
  return out;
}

/**
 * Accept any invite form and return `{syncCode, householdId|null,
 * endpointHint?}`: a `kc3.` compact code, a legacy v2 JSON bundle
 * (`{v:"2", householdId, syncCode, …}`), or a raw syncCode (householdId
 * null — the caller must supply the label explicitly). Framing and UTF-8
 * are strictly validated, but no crypto is checked: kc3 carries no kid/hash,
 * so (like the raw-syncCode path) a well-formed-but-foreign input just
 * derives a wrong, empty bucket — enrollment itself is the capability check.
 *
 * SECURITY: the endpointHint is unauthenticated transport (anyone who can
 * hand you an invite string chooses it). Never let it silently select the
 * server — see resolveInviteBase, which requires explicit opt-in.
 */
export function parseInvite(input) {
  const trimmed = String(input ?? '').replace(OUTER_ASCII_WHITESPACE, '');
  if (!trimmed) throw notInvite();
  if (trimmed.startsWith(INVITE_COMPACT_PREFIX)) return parseCompactInvite(trimmed);
  if (trimmed.startsWith('{')) {
    let obj;
    try {
      obj = JSON.parse(trimmed);
    } catch {
      throw notInvite();
    }
    if (!obj || obj.v !== '2' || typeof obj.householdId !== 'string' || !obj.householdId
      || typeof obj.syncCode !== 'string' || !obj.syncCode) throw notInvite();
    const out = { syncCode: obj.syncCode, householdId: obj.householdId };
    if (typeof obj.endpointHint === 'string' && obj.endpointHint) out.endpointHint = obj.endpointHint;
    return out;
  }
  return { syncCode: trimmed, householdId: null };
}

/** Local-dev default base (no TLS): used only when no explicit base and no
 * invite hint apply. */
export const LOCAL_DEV_BASE = 'http://127.0.0.1:8787/api';

/**
 * Decide which server base to enroll against, securely by default.
 *
 * Precedence: explicitBase > invite hint (ONLY with allowHint opt-in) >
 * local-dev default. An invite hint with no explicit base and no opt-in
 * THROWS naming the hint: the hint is unauthenticated transport, and a
 * tampered invite would otherwise redirect enrollment — and the bearer
 * token minted from it — to an attacker's server (credential
 * open-redirect). Callers obtain opt-in via an explicit user action
 * (quickstart: --use-invite-hint / KEEPCOOKING_USE_HINT=1) after showing
 * the user exactly which server the hint names.
 *
 * The hint is validated HERE (not just in quickstart): https only, http
 * only for local hosts — exported consumers may pass the result straight
 * to setupAgent, so an http:// or ftp:// hint must never come back, even
 * with opt-in. quickstart re-validates (query/fragment/whitespace) as a
 * second gate.
 *
 * Returns `{base, source}` where source is 'explicit' | 'invite hint' |
 * 'default'. Throws when a decision cannot be made safely.
 */
export function resolveInviteBase(explicitBase, endpointHint, allowHint) {
  if (explicitBase) return { base: explicitBase, source: 'explicit' };
  if (endpointHint) {
    const hint = checkHintUrl(endpointHint);
    if (allowHint) return { base: hint, source: 'invite hint' };
    throw new Error(
      `The invite names server ${shqHint(hint)}, but no explicit base was given.`
      + ` The hint is unauthenticated — a tampered invite could redirect your credentials`
      + ` elsewhere. Verify it, then either set BASE=${shqHint(hint)} (or --base) explicitly`
      + ` or re-run with --use-invite-hint (KEEPCOOKING_USE_HINT=1) to accept this hint.`,
    );
  }
  return { base: LOCAL_DEV_BASE, source: 'default' };
}

/** True for loopback / local-development hostnames (http allowed). */
function isLocalHost(host) {
  const h = String(host).toLowerCase();
  return h === 'localhost' || h === '127.0.0.1' || h === '::1' || h.endsWith('.local') || h.endsWith('.localhost');
}

/**
 * Validate an unauthenticated hint URL for use as a server base: https, or
 * http on a local host. Returns the unchanged input. Throws otherwise, so
 * ftp://, public http://, and non-URL hints can never become a base.
 */
function checkHintUrl(hint) {
  if (/[\s'"]/.test(hint)) {
    throw new Error(`The invite names a server value that is not a plain URL (whitespace or quotes) — set BASE explicitly to a verified server.`);
  }
  let url;
  try {
    url = new URL(hint);
  } catch {
    throw new Error(`The invite names server ${shqHint(hint)}, which is not a valid URL — set BASE explicitly to a verified server.`);
  }
  if (url.protocol === 'https:') return checkedHint(hint, url);
  if (url.protocol === 'http:' && isLocalHost(url.hostname)) return checkedHint(hint, url);
  throw new Error(
    `The invite names server ${shqHint(hint)}, which is not an acceptable base`
    + ` (https required; http only for local hosts) — set BASE explicitly to a verified server.`,
  );
}

/**
 * Query strings and fragments are never part of a base: setupAgent would
 * append /api to a malformed enrollment URL. Rejected here (shared
 * validator) and again in quickstart's own base check (which also covers
 * explicit --base values that never pass through here).
 */
function checkedHint(hint, url) {
  if (url.search || url.hash) {
    throw new Error(`The invite names a server with a query or fragment (${shqHint(hint)}) — set BASE explicitly to a verified server origin + /api path.`);
  }
  return hint;
}

/**
 * Shell- and terminal-safe display of an unauthenticated value: control
 * characters stripped (no ANSI spoofing / line-break injection), wrapped in
 * POSIX single quotes with embedded quotes escaped — safe to print and, if
 * the user verifies it, to paste.
 */
function shqHint(v) {
  const clean = String(v).replace(/[\x00-\x1f\x7f]/g, '');
  return `'${clean.replace(/'/g, `'\\''`)}'`;
}

async function hkdf(ikmStr, salt, info) {
  const ikm = await crypto.subtle.importKey('raw', enc.encode(ikmStr), 'HKDF', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits(
    { name: 'HKDF', hash: 'SHA-256', salt: enc.encode(salt), info: enc.encode(info) },
    ikm,
    256,
  );
  return new Uint8Array(bits);
}

/** Derive every client value from the device encryption key alone. */
export async function deriveAll(syncCode, householdId) {
  const kid = bytesToB64Url(await crypto.subtle.digest('SHA-256', enc.encode(syncCode))).slice(0, 12);
  const householdHash = bytesToHex(
    await crypto.subtle.digest('SHA-256', enc.encode(`smidgen-hh-v1${syncCode}${householdId}`)),
  );
  const agentRaw = await hkdf(syncCode, 'smidgen-agent-v1', `smidgen-agent-v1/hh:${householdId}/kid:${kid}`);
  const dataKey = await hkdf(syncCode, 'smidgen-sync-v1', `smidgen-sync-v1/hh:${householdId}/kid:${kid}`);
  return {
    kid,
    householdHash,
    hashPrefix8: householdHash.slice(0, 8),
    token: bytesToB64Url(agentRaw),
    verifier: bytesToHex(await crypto.subtle.digest('SHA-256', agentRaw)),
    dataKey,
  };
}

/** Domain separator for the E2E header associated-data binding. Must match
 * `e2eADContext` (iOS SyncCrypto.swift) / `E2E_AD_CONTEXT` (Android
 * SyncCrypto.kt): AES-GCM authenticates (but does not encrypt) these bytes,
 * so a blind-server header swap fails open instead of decrypting under a
 * forged header. Encoded as a JSON string array — deterministic. */
export const E2E_AD_CONTEXT = 'smidgen-e2e-ad-v1';

/**
 * Canonical associated data binding the sealed payload to its plaintext
 * routing header. Parts (all strings): [context, v, alg, kid,
 * householdHash, id, updatedAtMillis, deviceId, deletedFlag, entity].
 * `updatedAt` binds whole MILLISECONDS parsed from the exact wire string —
 * the same value both sides recompute after the JSON round-trip.
 *
 * AGENT RULE: callers MUST pass a whole-second wire string here (see
 * `canonicalE2EUpdatedAt`). Whole-second input makes the iOS millisecond
 * formula and the Android floor-to-seconds formula produce the SAME value,
 * so the envelope authenticates on both current app implementations.
 */
export function e2eHeaderAD({ v = 2, alg = 'AES-GCM-256', kid, householdHash, id, updatedAt, deviceId, deleted = false, entity }) {
  const millis = Math.floor(Date.parse(updatedAt));
  const parts = [E2E_AD_CONTEXT, String(v), alg, kid, householdHash, id, String(millis), deviceId, deleted ? '1' : '0', entity];
  return enc.encode(JSON.stringify(parts));
}

/** Floor any timestamp to a whole-second ISO-8601 wire string (`...000Z`).
 * Agent envelopes MUST be sealed with this form (see the header rule above):
 * nonzero millis would bind an AD value Android's floor-to-seconds
 * `canonicalE2EMillis` can never reproduce. */
export function canonicalE2EUpdatedAt(updatedAt) {
  return new Date(Math.floor(Date.parse(updatedAt) / 1000) * 1000).toISOString();
}

// Monotonic whole-second sealer: floored values that do not advance past the
// previous seal move forward to the next whole second, so rapid seals of one
// entity never tie (the server keeps the earlier envelope on equal
// timestamps). Module-level: all seals from this import share the clock.
let lastSealedMillis = 0;

/** Whole-second ISO string strictly after every previous seal from this module. */
export function nextAgentUpdatedAt(updatedAt) {
  let ms = Math.floor(Date.parse(updatedAt) / 1000) * 1000;
  if (ms <= lastSealedMillis) ms = lastSealedMillis + 1000;
  lastSealedMillis = ms;
  return new Date(ms).toISOString();
}

/** AES-GCM-256 encrypt a v1 SyncEnvelope payload into an EncryptedEnvelope.
 * Wire format mirrors the apps exactly: ONLY `payload` is sealed; the header
 * stays plaintext and is bound via `e2eHeaderAD` as AES-GCM associated data,
 * so iOS/Android open agent-sealed envelopes (and vice versa).
 * `updatedAt` is canonicalized to a strictly increasing whole-second value
 * before sealing (see the header rule above), so the wire header and the
 * bound AD always carry a `.000Z` value both app implementations reproduce
 * — and rapid seals never tie. */
export async function encryptEnvelope(dataKey, { kid, householdHash, id, entity, updatedAt, deviceId, deleted = false, payload }) {
  const wireUpdatedAt = nextAgentUpdatedAt(updatedAt);
  const key = await crypto.subtle.importKey('raw', dataKey, 'AES-GCM', false, ['encrypt']);
  const ad = e2eHeaderAD({ kid, householdHash, id, updatedAt: wireUpdatedAt, deviceId, deleted, entity });
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce, additionalData: ad }, key, enc.encode(JSON.stringify(payload)));
  return {
    v: 2,
    alg: 'AES-GCM-256',
    kid,
    householdHash,
    id,
    entity,
    updatedAt: wireUpdatedAt,
    deviceId,
    deleted,
    nonce: bytesToB64(nonce),
    ciphertext: bytesToB64(ct),
  };
}

/** Decrypt an EncryptedEnvelope back to the v1 SyncEnvelope wire object
 * ({id, updatedAt, deviceId, deleted, entity, payload}): rebuilds the header
 * AD from the envelope and passes it as associated data, so boxes sealed
 * without it (or under a tampered header) fail authentication.
 * Decryption logic is unchanged by the agent whole-second rule — it binds
 * whatever wire string the envelope carries. Agent envelopes always carry
 * `.000Z` (see `encryptEnvelope`), which is what makes them open on both
 * the iOS millisecond and Android floor-to-seconds AD formulas. */
export async function decryptEnvelope(dataKey, env) {
  const key = await crypto.subtle.importKey('raw', dataKey, 'AES-GCM', false, ['decrypt']);
  const ad = e2eHeaderAD({
    v: env.v,
    alg: env.alg,
    kid: env.kid,
    householdHash: env.householdHash,
    id: env.id,
    updatedAt: env.updatedAt,
    deviceId: env.deviceId,
    deleted: env.deleted,
    entity: env.entity,
  });
  const pt = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: b64ToBytes(env.nonce), additionalData: ad }, key, b64ToBytes(env.ciphertext));
  return {
    id: env.id,
    updatedAt: env.updatedAt,
    deviceId: env.deviceId,
    deleted: env.deleted ?? false,
    entity: env.entity,
    payload: JSON.parse(dec.decode(pt)),
  };
}

export async function enroll(base, { householdHash, householdId, verifier }, token) {
  const res = await fetch(`${base}/agent/enroll`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(token ? { 'x-agent-token': token } : {}) },
    body: JSON.stringify({ householdHash, householdId, verifier }),
  });
  if (res.status !== 201) throw new Error(`enroll failed: ${res.status} ${await res.text()}`);
  return res.json();
}

/** Minimal REST helper carrying only the key-derived token (no login). */
export function agentFetch(base, token) {
  return async (method, path, body) => {
    const res = await fetch(`${base}${path}`, {
      method,
      headers: { 'x-agent-token': token, 'content-type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
    const text = await res.text();
    let json = null;
    try {
      json = text ? JSON.parse(text) : null;
    } catch {
      json = { _raw: text };
    }
    return { status: res.status, json, text };
  };
}

/**
 * One-call key setup (the encryption-key simplification): from the syncCode
 * + household label alone, derive kid/householdHash/token/verifier/dataKey,
 * enroll, and verify with /agent/status. Returns everything the
 * agent needs (token + dataKey + api helper). The syncCode never leaves the
 * caller — the wire carries only derived values: householdHash +
 * householdId label (enrollment binding), the verifier hash, and the token
 * as the x-agent-token bearer. Never run this against an untrusted base URL.
 */
export async function setupAgent(base, syncCode, householdId) {
  const derived = await deriveAll(syncCode, householdId);
  const clean = String(base).replace(/\/$/, '');
  const apiBase = clean.endsWith('/api') ? clean : `${clean}/api`;
  await enroll(apiBase, { householdHash: derived.householdHash, householdId, verifier: derived.verifier });
  const api = agentFetch(apiBase, derived.token);
  const status = await api('GET', '/agent/status');
  if (status.status !== 200) throw new Error(`agent status failed: ${status.status} ${status.text}`);
  return { ...derived, householdId, apiBase, api, status: status.json };
}
