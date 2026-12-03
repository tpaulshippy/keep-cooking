import { describe, it, expect } from 'vitest';
import { createApp } from '../src/index';
import { MemoryStore } from '../src/store';
import { buildLlmsTxt } from '../src/discover';

function app() {
  return createApp(new MemoryStore(), { baseUrl: 'https://api.keepcooking.local', secret: 'test-secret' });
}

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

  it('root aliases serve the same payloads (workers.dev / local)', async () => {
    const a = app();
    expect((await a.request('/llms.txt')).status).toBe(200);
    const catalog = await a.request('/.well-known/api-catalog');
    expect(catalog.status).toBe(200);
    expect(catalog.headers.get('content-type')).toContain('linkset+json');
    const body = (await catalog.json()) as { linkset: unknown[] };
    expect(Array.isArray(body.linkset)).toBe(true);
    expect((await a.request('/.well-known/agent.json')).status).toBe(200);
  });

  it('discovery routes are public and advertised via Link headers', async () => {
    const a = app();
    expect((await a.request('/api/agent/card', { headers: { 'x-agent-token': 'short' } })).status).toBe(200);
    const openapi = await a.request('/api/openapi.json');
    expect(openapi.status).toBe(200);
    expect(openapi.headers.get('link')).toContain('llms.txt');
  });

  it('marketing llms.txt matches the API builder for the prod origin', async () => {
    const { readFileSync } = await import('node:fs');
    const file = readFileSync(
      new URL('../../sites/marketing/public/llms.txt', import.meta.url),
      'utf8',
    );
    expect(file).toBe(buildLlmsTxt('https://keepcooking.app/api', 'https://keepcooking.app'));
  });
});
