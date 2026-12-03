// Agent discovery payloads (single source of truth for LLM entry-points).
//
// Best-practice summary (Nov 2026 research):
// - /llms.txt — community proposal (llms-txt v2.1): curated Markdown index.
//   Cheap, helps agents pointed at the docs. Not a crawler magnet.
// - /.well-known/api-catalog — IETF RFC 9727 (Proposed Standard): the
//   standardized "here are my APIs" pointer. Highest value for HTTP APIs.
// - /.well-known/agent.json — compatibility pointer (A2A registered name is
//   agent-card.json, but we do NOT speak A2A JSON-RPC, so we serve a plain
//   discovery card under agent.json and never claim A2A support).
// - MCP server-card — leave tools to runtime `server/discover` + `tools/list`;
//   the static card only repeats transport + docs pointers (no tool dump to
//   go stale).
//
// All payloads are public (no auth): they describe how to authenticate, they
// are not authenticated. Crypto strings (smidgen-*) are frozen domain
// separators — renaming orphans buckets (see docs/e2e-v1.md).

export const DISCOVER_VERSION = '0.1.0';

export function buildBaseUrl(baseUrl: string): string {
  return baseUrl.replace(/\/$/, '').replace(/\/api$/, '');
}

export function buildApiBase(baseUrl: string): string {
  const b = baseUrl.replace(/\/$/, '');
  return b.endsWith('/api') ? b : `${b}/api`;
}

/** Curated LLM entry-point (llms.txt v2.1 shape: H1 + blockquote + H2 sections). */
export function buildLlmsTxt(apiBase: string, origin: string): string {
  return `# Keep Cooking API

> Keep Cooking is an MIT open-source recipe backend (recipes, plans, grocery lists, pantry, menus, clip/ingest, share, export). Agents holding ONLY the device encryption key (syncCode, no password/login) can do everything the app can via plain REST (x-agent-token) or MCP (POST /mcp).

Base URL: ${apiBase}/

## Start here (2 minutes)

- [Agent quickstart (one command, key-only auth)](https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/quickstart.mjs): derive from syncCode + enroll + status with a single script call (single setupAgent call in lib.mjs)
- [REST examples (curl)](https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/rest.md): enroll, recipes → plan → list, blind sync pipe
- [MCP usage](https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/mcp.md): initialize, server/discover, tools/list, tools/call (live tool list — never a static dump)
- [Agent auth + blindness scope](https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/README.md): what the server ever sees in plaintext

## Machine-readable contracts

- [OpenAPI (this API)](${apiBase}/openapi.json): every REST route, schema, and auth header
- [MCP tools/list](${apiBase}/mcp): POST {"jsonrpc":"2.0","id":1,"method":"tools/list"} with x-agent-token
- [Agent discovery card](${apiBase}/agent/card): JSON pointers to REST, MCP, OpenAPI, llms.txt
- [API catalog (RFC 9727)](${origin}/.well-known/api-catalog): linkset to this API

## Auth (key-only, no login)

- [Enroll](https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/rest.md#enroll-once-per-household-reenroll-to-rotate): POST /agent/enroll {householdHash, householdId, verifier} — server stores the verifier hash plus the householdHash/label binding (never key material)
- The syncCode NEVER leaves the agent machine. Derive kid / householdHash / token / verifier locally with docs/agents/lib.mjs deriveAll(syncCode, householdId). Present the token as x-agent-token.
- Private content uses the blind pipe: encrypt locally with encryptEnvelope(dataKey, …), then PUT /v2/sync/:hash. The server stores opaque bytes plus plaintext routing headers only (v/alg/kid/householdHash/id/updatedAt/deviceId — see the README blindness table).

## Rules for agents

- Prefer MCP (tools/list → tools/call) over hand-writing REST; it carries the same Store validation.
- v1 routes (/recipes, /lists, /pantry, /plans, /menus) are plaintext (legacy, out-of-scope for zero-knowledge). Use /v2/sync for private recipe content.
- Reads are scoped to the enrolled household (out-of-scope reads are 404, never confirming existence); REST writes require an explicit matching householdId (403 otherwise), while MCP mutations default an omitted householdId to the enrolled household (403 on mismatch); unknown tokens are 401.
`;
}

/** Minimal agent card (NOT an A2A card — we speak REST + MCP, not A2A JSON-RPC). */
export function buildAgentCard(apiBase: string, origin: string) {
  return {
    name: 'keep-cooking-agent',
    version: DISCOVER_VERSION,
    description:
      'Key-only agent interface to Keep Cooking (recipes, plans, lists, pantry, menus, clip, share, export, blind E2E sync). Auth is the device encryption key alone via x-agent-token; no password or login.',
    protocol: 'rest+mcp',
    auth: {
      scheme: 'x-agent-token',
      how: 'deriveAll(syncCode, householdId) in docs/agents/lib.mjs (https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/lib.mjs), POST /agent/enroll {householdHash, householdId, verifier}, then send x-agent-token',
      keyNeverSent: true,
      serverStores: 'verifier hash plus the householdHash/label binding (never key material)',
    },
    interfaces: {
      rest: {
        base: apiBase,
        openapi: `${apiBase}/openapi.json`,
        enroll: `${apiBase}/agent/enroll`,
        status: `${apiBase}/agent/status`,
      },
      mcp: {
        endpoint: `${apiBase}/mcp`,
        handshake: ['server/discover', 'initialize'],
        list: 'tools/list',
        call: 'tools/call',
      },
      blindSync: 'PUT/GET /v2/sync/:hash with locally-encrypted EncryptedEnvelopes',
    },
    docs: {
      llmsTxt: `${apiBase}/llms.txt`,
      quickstart:
        'https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/quickstart.mjs (one command: derive + enroll + status)',
      rest: 'https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/rest.md',
      mcp: 'https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/mcp.md',
      overview: 'https://github.com/tpaulshippy/keep-cooking/blob/main/docs/agents/README.md',
    },
    apiCatalog: `${origin}/.well-known/api-catalog`,
  };
}

/** RFC 9727 linkset pointing at this API. Served as application/linkset+json. */
export function buildApiCatalog(apiBase: string, origin: string) {
  return {
    linkset: [
      {
        anchor: `${origin}/.well-known/api-catalog`,
        item: [{ href: apiBase, title: 'Keep Cooking API' }],
      },
      {
        anchor: apiBase,
        'service-desc': [
          { href: `${apiBase}/openapi.json`, type: 'application/vnd.oai.openapi+json' },
        ],
        'service-doc': [{ href: `${apiBase}/llms.txt`, type: 'text/markdown' }],
        status: [{ href: `${apiBase}/health`, type: 'application/json' }],
      },
    ],
  };
}
