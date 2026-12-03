// Agent quickstart — the encryption-key simplification in one command.
//
// Before: derive kid, householdHash, token, verifier by hand (node -e x3),
// POST /agent/enroll with the verifier, then GET /agent/status to confirm.
// Now: one script, one invite (or syncCode + household label), zero secrets
// on disk. The syncCode never leaves this machine: enrollment sends the derived
// householdHash + householdId label + verifier hash, and the derived token is
// presented as the x-agent-token bearer afterwards. It is still secret
// material — treat the printed token like a password.
//
// Preferred usage (nothing secret in shell history or process args):
//   read -rs -p 'invite code: ' KEEPCOOKING_INVITE && export KEEPCOOKING_INVITE && echo
//   export BASE='https://<your-worker>/api'
//   node docs/agents/quickstart.mjs
//
// The invite can be the `kc3.` copy code from Settings → Connect a new device
// or the legacy v2 JSON bundle — household label and server hint are read
// from it. Raw-syncCode usage still works (then the household label is
// required explicitly):
//   read -rs -p 'syncCode: ' KEEPCOOKING_KEY && export KEEPCOOKING_KEY && echo
//   export KEEPCOOKING_HOUSEHOLD='<householdId>' BASE='https://<your-worker>/api'
//   node docs/agents/quickstart.mjs
//
// Flags (--invite/--syncCode/--household/--base) are accepted for non-interactive
// use, but secret-bearing flags land in shell history — prefer the env vars.
// An explicit --household must match the invite's label (mismatch exits 2).
// Server selection: an explicit --base/BASE wins; the invite's endpoint hint
// is used ONLY with --use-invite-hint (KEEPCOOKING_USE_HINT=1), because the
// hint is unauthenticated and a tampered invite could otherwise redirect your
// credentials to another server. Built-in invites carry no hint at all —
// then set BASE explicitly, or omit it for the local-dev default.
// Raw syncCode still works but then the household label is required
// explicitly. http:// bases are allowed only for local dev hosts.
import { parseInvite, resolveInviteBase, setupAgent } from './lib.mjs';

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  if (i !== -1 && process.argv[i + 1]) return process.argv[i + 1];
  const eq = process.argv.find((a) => a.startsWith(`--${name}=`));
  return eq ? eq.slice(name.length + 3) : undefined;
}

/** Quote a value for safe copy-paste into POSIX shells. */
function shq(v) {
  return `'${String(v).replace(/'/g, `'\\''`)}'`;
}

function normalizeBase(raw) {
  if (/[\s'"]/.test(raw)) {
    console.error(`Invalid --base/BASE: it contains whitespace or quotes (never legitimate in a base URL, and unsafe to paste into export statements).`);
    process.exit(2);
  }
  let url;
  try {
    url = new URL(raw);
  } catch {
    console.error(`Invalid --base/BASE: ${raw} (expected an https:// URL, or http:// for local dev hosts).`);
    process.exit(2);
  }
  if (url.protocol !== 'https:' && url.protocol !== 'http:') {
    console.error(`Refusing non-HTTP(S) base: ${url.protocol}//…`);
    process.exit(2);
  }
  const host = url.hostname.toLowerCase();
  const local = host === 'localhost' || host === '127.0.0.1' || host === '::1' || host.endsWith('.local') || host.endsWith('.localhost');
  if (url.protocol === 'http:' && !local) {
    console.error(`Refusing http:// base for ${host}: enrollment sends the verifier and the token goes out as a bearer afterwards — use https:// (http:// is allowed only for local dev hosts).`);
    process.exit(2);
  }
  if (url.search || url.hash) {
    console.error(`Invalid --base/BASE: query strings and fragments are not part of a base URL (${raw}). Pass the plain origin + /api path.`);
    process.exit(2);
  }
  const clean = raw.replace(/\/$/, '');
  return clean.endsWith('/api') ? clean : `${clean}/api`;
}

/** A present-but-valueless flag (e.g. `--base` with nothing after it, or
 * followed by another flag) must fail loudly — silently falling through to
 * the env var or default would enroll against the wrong endpoint. */
function requireValue(name, value) {
  if (value !== undefined) return value;
  if (process.argv.includes(`--${name}`)) {
    console.error(`--${name} was passed with no value — provide one inline (--${name}=…) or drop the flag to use the environment.`);
    process.exit(2);
  }
  return undefined;
}

const RAW_BASE = requireValue('base', arg('base')) || process.env.BASE || null;
let BASE;
let baseSource = 'default';
const USE_HINT = process.argv.includes('--use-invite-hint') || process.env.KEEPCOOKING_USE_HINT === '1';
// Key input: --invite/KEEPCOOKING_INVITE wins; a kc3./JSON value pasted as
// the syncCode is auto-detected (pasting a copy code where the raw key was
// expected used to enroll a wrong bucket — now it just works).
let INVITE = requireValue('invite', arg('invite')) || process.env.KEEPCOOKING_INVITE || null;
let KEY = requireValue('syncCode', arg('syncCode')) || requireValue('key', arg('key')) || process.env.KEEPCOOKING_KEY;
let inviteParsed = null;
if (!INVITE && KEY && /^\s*(kc3\.|\{)/.test(KEY)) {
  INVITE = KEY;
  KEY = null;
}
if (INVITE) {
  try {
    inviteParsed = parseInvite(INVITE);
  } catch (e) {
    console.error(`Invalid invite: ${e.message} (expected the kc3. copy code, the legacy v2 JSON bundle, or a raw syncCode).`);
    process.exit(2);
  }
  KEY = inviteParsed.syncCode;
}
const EXPLICIT_HH = requireValue('household', arg('household')) || process.env.KEEPCOOKING_HOUSEHOLD || null;
if (inviteParsed && EXPLICIT_HH && EXPLICIT_HH !== inviteParsed.householdId) {
  console.error(`--household/KEEPCOOKING_HOUSEHOLD (${EXPLICIT_HH}) does not match the invite's label (${inviteParsed.householdId}) — refusing to enroll the wrong bucket.`);
  process.exit(2);
}
const HOUSEHOLD = EXPLICIT_HH || (inviteParsed ? inviteParsed.householdId : null);
if (RAW_BASE) {
  BASE = normalizeBase(RAW_BASE);
  baseSource = 'explicit';
} else {
  // Secure by default: an invite hint selects the server ONLY with explicit
  // opt-in (it is unauthenticated transport). Otherwise this throws naming
  // the hinted server and telling the user how to proceed.
  try {
    const resolved = resolveInviteBase(null, inviteParsed ? inviteParsed.endpointHint : null, USE_HINT);
    BASE = normalizeBase(resolved.base);
    baseSource = resolved.source;
  } catch (e) {
    console.error(e.message);
    process.exit(2);
  }
}

if (arg('syncCode') || arg('key') || arg('invite')) {
  console.error('warning: --syncCode/--invite puts secrets in shell history and process args; prefer KEEPCOOKING_KEY / KEEPCOOKING_INVITE (e.g. read -rs -p "invite code: " KEEPCOOKING_INVITE).');
}

if (!KEY) {
  console.error('Missing invite or syncCode. Paste the kc3. copy code (KEEPCOOKING_INVITE) or set KEEPCOOKING_KEY — from Settings → Connect a new device, or the app recovery kit.');
  process.exit(2);
}
if (!HOUSEHOLD) {
  console.error('Missing household label. Pass --household <id> or KEEPCOOKING_HOUSEHOLD=<id> — there is no default, enrolling the wrong bucket locks you out of the intended household.');
  process.exit(2);
}

const s = await setupAgent(BASE, KEY, HOUSEHOLD);
console.log(`ok enrolled household "${s.householdId}" (hashPrefix8=${s.hashPrefix8}, kid=${s.kid}) via base from ${baseSource}`);
console.log(`syncCode never sent — server stores the verifier hash plus the householdHash/label binding.`);
console.log(``);
console.log(`export TOKEN=${shq(s.token)}`);
console.log(`export BASE=${shq(s.apiBase)} HH=${shq(s.householdId)}`);
console.log(``);
console.log(`REST probe: curl -s $BASE/agent/status -H "x-agent-token: $TOKEN"`);
console.log(`MCP probe:  curl -s -X POST $BASE/mcp -H "x-agent-token: $TOKEN" -H 'content-type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | head -c 300`);
console.log(`Docs: ${s.apiBase}/llms.txt  ·  card: ${s.apiBase}/agent/card  ·  OpenAPI: ${s.apiBase}/openapi.json`);
