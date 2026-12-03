// Agent quickstart — the encryption-key simplification in one command.
//
// Before: derive kid, householdHash, token, verifier by hand (node -e x3),
// POST /agent/enroll with the verifier, then GET /agent/status to confirm.
// Now: one script, two inputs (syncCode + household label), zero secrets on
// disk. The syncCode never leaves this machine — only the derived verifier
// hash touches the wire.
//
// Usage:
//   node docs/agents/quickstart.mjs --syncCode '<from Settings → End-to-end encryption>' --household hh-demo --base https://<your-worker>/api
//   KEEPCOOKING_KEY='<syncCode>' KEEPCOOKING_HOUSEHOLD=hh-demo BASE=https://<your-worker>/api node docs/agents/quickstart.mjs
//
// Prints the derived token (export it), the MCP + REST entry-points, and a
// copy-paste curl/MCP probe. Exits non-zero when enroll or status fails.
import { setupAgent } from './lib.mjs';

function arg(name) {
  const i = process.argv.indexOf(`--${name}`);
  if (i !== -1 && process.argv[i + 1]) return process.argv[i + 1];
  const eq = process.argv.find((a) => a.startsWith(`--${name}=`));
  return eq ? eq.slice(name.length + 3) : undefined;
}

const RAW_BASE = (arg('base') || process.env.BASE || 'http://127.0.0.1:8787/api').replace(/\/$/, '');
const BASE = RAW_BASE.endsWith('/api') ? RAW_BASE : `${RAW_BASE}/api`;
const KEY = arg('syncCode') || arg('key') || process.env.KEEPCOOKING_KEY;
const HOUSEHOLD = arg('household') || process.env.KEEPCOOKING_HOUSEHOLD || 'hh-agent-demo';

if (!KEY) {
  console.error('Missing syncCode. Pass --syncCode <key> or KEEPCOOKING_KEY=<key> (from the app recovery kit).');
  process.exit(2);
}

const s = await setupAgent(BASE, KEY, HOUSEHOLD);
console.log(`ok enrolled household "${s.householdId}" (hashPrefix8=${s.hashPrefix8}, kid=${s.kid})`);
console.log(`syncCode never sent — server stores only the verifier hash.`);
console.log(``);
console.log(`export TOKEN='${s.token}'`);
console.log(`export BASE='${s.apiBase}' HH='${s.householdId}'`);
console.log(``);
console.log(`REST probe: curl -s $BASE/agent/status -H "x-agent-token: $TOKEN"`);
console.log(`MCP probe:  curl -s -X POST $BASE/mcp -H "x-agent-token: $TOKEN" -H 'content-type: application/json' -d '{"jsonrpc":"2.0","id":1,"method":"tools/list"}' | head -c 300`);
console.log(`Docs: ${s.apiBase}/llms.txt  ·  card: ${s.apiBase}/agent/card  ·  OpenAPI: ${s.apiBase}/openapi.json`);
