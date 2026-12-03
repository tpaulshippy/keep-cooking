import { describe, it, expect } from 'vitest';
import { createApp } from '../src/index';
import { MemoryStore } from '../src/store';
import { buildAgentCard, buildApiCatalog, buildLlmsTxt } from '../src/discover';

function app() {
  return createApp(new MemoryStore(), { baseUrl: 'https://api.keepcooking.local', secret: 'test-secret' });
}

// Hono's test client serves requests from http://localhost, so the
// request-origin root aliases below are built for that origin.
const TEST_ORIGIN = 'http://localhost';
const TEST_API = `${TEST_ORIGIN}/api`;

describe('agent discovery (llms.txt + catalog + card)', () => {
  it('GET /api/llms.txt serves Markdown with H1, Base URL, and contract links', async () => {
    const res = await app().request('/api/llms.txt');
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toContain('text/markdown');
    const text = await res.text();
    expect(text.startsWith('# ')).toBe(true);
    expect(text).toContain('Base URL:');
    expect(text).toContain('/openapi.json');
    expect(text).toContain('/agent/card');
    expect(text).toContain('quickstart.mjs');
  });

  it('GET /api/agent/card points at REST, MCP, OpenAPI, and llms.txt', async () => {
    const res = await app().request('/api/agent/card');
    expect(res.status).toBe(200);
    const card = (await res.json()) as {
      interfaces: { rest: { base: string; openapi: string }; mcp: { endpoint: string } };
      docs: { llmsTxt: string };
    };
    expect(card.interfaces.rest.base).toContain('/api');
    expect(card.interfaces.rest.openapi).toContain('/openapi.json');
    expect(card.interfaces.mcp.endpoint).toContain('/mcp');
    expect(card.docs.llmsTxt).toContain('/llms.txt');
  });

  it('root aliases serve request-origin payloads equal to the builders (workers.dev / local)', async () => {
    const a = app();
    // llms.txt: exact builder output for the requesting origin.
    const llms = await a.request('/llms.txt');
    expect(llms.status).toBe(200);
    expect(await llms.text()).toBe(buildLlmsTxt(TEST_API, TEST_ORIGIN));
    // api-catalog: exact linkset for the requesting origin.
    const catalog = await a.request('/.well-known/api-catalog');
    expect(catalog.status).toBe(200);
    expect(catalog.headers.get('content-type')).toContain('linkset+json');
    expect(await catalog.json()).toEqual(buildApiCatalog(TEST_API, TEST_ORIGIN));
    // agent.json: exact card for the requesting origin.
    const agentJson = await a.request('/.well-known/agent.json');
    expect(agentJson.status).toBe(200);
    expect(await agentJson.json()).toEqual(buildAgentCard(TEST_API, TEST_ORIGIN));
  });

  it('discovery routes are public and advertised via Link headers', async () => {
    const a = app();
    expect((await a.request('/api/agent/card', { headers: { 'x-agent-token': 'short' } })).status).toBe(200);
    expect((await a.request('/llms.txt', { headers: { 'x-agent-token': 'short' } })).status).toBe(200);
    const openapi = await a.request('/api/openapi.json');
    expect(openapi.status).toBe(200);
    expect(openapi.headers.get('link')).toContain('llms.txt');
  });

  it('marketing static files match the API builders for the prod origin', async () => {
    const { readFileSync } = await import('node:fs');
    const root = new URL('../../sites/marketing/public/', import.meta.url);
    const apiBase = 'https://keepcooking.app/api';
    const origin = 'https://keepcooking.app';
    expect(readFileSync(new URL('llms.txt', root), 'utf8')).toBe(buildLlmsTxt(apiBase, origin));
    expect(JSON.parse(readFileSync(new URL('.well-known/agent.json', root), 'utf8'))).toEqual(
      buildAgentCard(apiBase, origin),
    );
    expect(JSON.parse(readFileSync(new URL('.well-known/api-catalog', root), 'utf8'))).toEqual(
      buildApiCatalog(apiBase, origin),
    );
  });
});
