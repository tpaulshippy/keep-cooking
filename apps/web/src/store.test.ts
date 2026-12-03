import { describe, expect, it, beforeEach } from 'vitest';
import { lwwMerge, mergeInto, visible, Store, type SyncEnvelope } from './store';

// Minimal localStorage stub for the node test env (app runs in browsers).
if (typeof localStorage === 'undefined') {
  const mem = new Map<string, string>();
  (globalThis as Record<string, unknown>).localStorage = {
    getItem: (k: string) => (mem.has(k) ? mem.get(k)! : null),
    setItem: (k: string, v: string) => void mem.set(k, String(v)),
    removeItem: (k: string) => void mem.delete(k),
    clear: () => mem.clear(),
  };
}

function env(id: string, updatedAt: string, title: string, deleted = false, deviceId = 'test'): SyncEnvelope {
  return { id, updatedAt, deviceId, entity: 'recipe', deleted, payload: { title } };
}

describe('lwwMerge', () => {
  it('newer wins', () => {
    const a = env('x', '2026-01-01T00:00:00.000Z', 'old');
    const b = env('x', '2026-01-02T00:00:00.000Z', 'new');
    expect(lwwMerge(a, b).payload).toEqual({ title: 'new' });
    expect(lwwMerge(b, a).payload).toEqual({ title: 'new' });
  });

  it('tie takes incoming (remote-wins, matches native SyncEngine)', () => {
    const stored = env('x', '2026-01-01T00:00:00.000Z', 'stored', false, 'device-a');
    const remote = env('x', '2026-01-01T00:00:00.000Z', 'remote', false, 'device-b');
    expect(lwwMerge(stored, remote).payload).toEqual({ title: 'remote' });
  });

  it('identical same-device replay is a no-op', () => {
    const a = env('x', '2026-01-01T00:00:00.000Z', 'same', false, 'device-a');
    const b = env('x', '2026-01-01T00:00:00.000Z', 'same-changed', false, 'device-a');
    expect(lwwMerge(a, b)).toBe(a);
  });

  it('tombstones merge like any envelope', () => {
    const live = env('x', '2026-01-01T00:00:00.000Z', 'live');
    const tomb = env('x', '2026-01-02T00:00:00.000Z', 'live', true);
    const merged = mergeInto([live], tomb);
    expect(merged[0].deleted).toBe(true);
    expect(visible(merged)).toHaveLength(0);
  });
});

describe('outbox converge (airplane-mode edit)', () => {
  beforeEach(() => localStorage.clear());

  it('queues offline edits and converges on replay', () => {
    const store = new Store();
    store.clearAll();
    // Airplane mode: edit while offline.
    const local = store.upsert('recipe', 'r1', { title: 'Local edit' });
    expect(store.state.outbox).toHaveLength(1);
    // Server had a stale copy; remote applies LWW.
    store.applyRemote(env('r1', '2020-01-01T00:00:00.000Z', 'Stale server'));
    const found = store.state.recipes.find((e) => e.id === 'r1');
    expect((found?.payload as { title: string }).title).toBe('Local edit');
    // Push succeeds later; outbox drains by identity; replay is a no-op.
    store.drainOutbox([{ id: local.id, updatedAt: local.updatedAt }]);
    expect(store.state.outbox).toHaveLength(0);
    store.applyRemote({ ...local });
    expect(store.state.recipes.find((e) => e.id === 'r1')?.payload).toEqual({ title: 'Local edit' });
  });

  it('tie converges to remote (airplane-mode both edited)', () => {
    const store = new Store();
    store.clearAll();
    const t = '2026-03-01T12:00:00.000Z';
    store.state.recipes = [env('r1', t, 'Local title', false, 'device-local')];
    store.applyRemote(env('r1', t, 'Server title', false, 'device-server'));
    const got = store.state.recipes.find((e) => e.id === 'r1')?.payload as { title: string };
    expect(got.title).toBe('Server title');
  });

  it('drops the queued local envelope when the remote tie winner is applied', () => {
    const store = new Store();
    store.clearAll();
    const t = '2026-03-01T12:00:00.000Z';
    const local = store.upsert('recipe', 'r1', { title: 'Local title' });
    // Same timestamp, different device: the remote wins the tie...
    store.state.recipes = [{ ...local, updatedAt: t, deviceId: 'device-local' }];
    store.state.outbox = [{ ...local, updatedAt: t, deviceId: 'device-local' }];
    store.applyRemote(env('r1', t, 'Server title', false, 'device-server'));
    const got = store.state.recipes.find((e) => e.id === 'r1')?.payload as { title: string };
    expect(got.title).toBe('Server title');
    // ...and the superseded local envelope no longer sits in the outbox.
    expect(store.state.outbox.filter((e) => e.id === 'r1')).toHaveLength(0);
  });

  it('keeps a newer local edit queued when an older remote arrives', () => {
    const store = new Store();
    store.clearAll();
    const local = store.upsert('recipe', 'r1', { title: 'Local v2' });
    store.state.recipes = [{ ...local, updatedAt: '2026-03-02T00:00:00.000Z' }];
    store.state.outbox = [{ ...local, updatedAt: '2026-03-02T00:00:00.000Z' }];
    store.applyRemote(env('r1', '2026-03-01T00:00:00.000Z', 'Stale server', false, 'device-server'));
    const got = store.state.recipes.find((e) => e.id === 'r1')?.payload as { title: string };
    expect(got.title).toBe('Local v2');
    expect(store.state.outbox.filter((e) => e.id === 'r1')).toHaveLength(1);
  });
});

describe('drainOutbox identity', () => {
  beforeEach(() => localStorage.clear());

  it('acks by (id, updatedAt): a newer unsent edit survives', () => {
    const store = new Store();
    store.clearAll();
    store.upsert('recipe', 'r1', { title: 'v1' });
    store.upsert('recipe', 'r1', { title: 'v2' });
    // Force distinct timestamps for determinism (same-ms upserts are legal).
    store.state.outbox[0] = { ...store.state.outbox[0], updatedAt: '2026-01-01T00:00:00.000Z' };
    store.state.outbox[1] = { ...store.state.outbox[1], updatedAt: '2026-01-02T00:00:00.000Z' };
    const drained = store.drainOutbox([{ id: 'r1', updatedAt: '2026-01-01T00:00:00.000Z' }]);
    expect(drained).toHaveLength(1);
    expect(store.state.outbox.map((e) => e.updatedAt)).toEqual(['2026-01-02T00:00:00.000Z']);
    expect(store.state.outbox[0].payload).toEqual({ title: 'v2' });
  });
});

describe('reconcileLocalId', () => {
  beforeEach(() => localStorage.clear());

  it('replaces the local id with the server record, rewrites pending outbox ids', () => {
    const store = new Store();
    store.clearAll();
    const local = store.upsert('recipe', 'local-id', { title: 'Draft' });
    const later = store.upsert('recipe', 'local-id', { title: 'Draft v2' });
    void later;
    store.reconcileLocalId('local-id', {
      id: 'server-id',
      updatedAt: '2026-04-01T00:00:00.000Z',
      deviceId: 'web',
      entity: 'recipe',
      payload: { title: 'Draft v2' },
    });
    expect(store.state.recipes.map((e) => e.id)).toEqual(['server-id']);
    expect(store.state.outbox.every((e) => e.id === 'server-id')).toBe(true);
    expect(local.id).toBe('local-id'); // original envelope untouched
  });
});

describe('legacy demo-seed migration', () => {
  beforeEach(() => localStorage.clear());

  function seedIds(store: Store): string[] {
    return store.state.recipes.map((e) => e.id).sort();
  }

  it('migrates a legacy-only store to the 15 contract seeds', () => {
    localStorage.setItem('kc.recipes', JSON.stringify([
      env('demo-pasta', '2026-01-01T00:00:00.000Z', 'Demo Pasta'),
      env('demo-tacos', '2026-01-01T00:00:00.000Z', 'Demo Tacos'),
      env('demo-soup', '2026-01-01T00:00:00.000Z', 'Demo Soup'),
    ]));
    const store = new Store();
    expect(store.state.recipes).toHaveLength(15);
    expect(seedIds(store).some((id) => id.startsWith('demo-'))).toBe(false);
    // Persisted so the migration runs once.
    const again = new Store();
    expect(seedIds(again)).toEqual(seedIds(store));
  });

  it('preserves user records while dropping legacy demos', () => {
    localStorage.setItem('kc.recipes', JSON.stringify([
      env('demo-pasta', '2026-01-01T00:00:00.000Z', 'Demo Pasta'),
      env('demo-tacos', '2026-01-01T00:00:00.000Z', 'Demo Tacos'),
      env('demo-soup', '2026-01-01T00:00:00.000Z', 'Demo Soup'),
      env('user-1', '2026-02-01T00:00:00.000Z', 'My Recipe'),
    ]));
    const store = new Store();
    expect(store.state.recipes).toHaveLength(16);
    expect(store.state.recipes.find((e) => e.id === 'user-1')?.payload).toEqual({ title: 'My Recipe' });
    expect(seedIds(store).some((id) => id.startsWith('demo-'))).toBe(false);
  });

  it('starts empty; demo seeds are opt-in via loadDemoSeeds', () => {
    const first = new Store();
    expect(first.state.recipes).toHaveLength(0);
    expect(first.loadDemoSeeds()).toBe(15);
    expect(first.state.recipes).toHaveLength(15);
    // Idempotent: second call adds nothing.
    expect(first.loadDemoSeeds()).toBe(0);
    const second = new Store();
    expect(seedIds(second)).toEqual(seedIds(first));
  });
});

describe('serverKnown provenance', () => {
  beforeEach(() => localStorage.clear());

  it('marks ids seen via applyRemote, never purely local upserts', () => {
    const store = new Store();
    store.clearAll();
    store.upsert('recipe', 'local-1', { title: 'Local' });
    expect(store.isServerKnown('recipe', 'local-1')).toBe(false);
    store.applyRemote(env('srv-1', '2026-04-01T00:00:00.000Z', 'Shared', false, 'other-device'));
    expect(store.isServerKnown('recipe', 'srv-1')).toBe(true);
    // Entity-scoped: the same id under another entity is a different record.
    expect(store.isServerKnown('plan', 'srv-1')).toBe(false);
  });

  it('survives reload via localStorage', () => {
    const store = new Store();
    store.clearAll();
    store.applyRemote(env('srv-9', '2026-04-01T00:00:00.000Z', 'Shared', false, 'other-device'));
    expect(new Store().isServerKnown('recipe', 'srv-9')).toBe(true);
  });
});

describe('pantry defaults', () => {
  beforeEach(() => localStorage.clear());

  it("defaults new pantry items to the 'Pantry' location", () => {
    const store = new Store();
    store.clearAll();
    const created = store.upsert('pantryItem', '', { name: 'Flour' });
    expect((created.payload as { location: string }).location).toBe('Pantry');
    // An explicit location (even blank-on-edit) is never overwritten.
    const edited = store.upsert('pantryItem', created.id, { ...(created.payload as object), location: '' });
    expect((edited.payload as { location: string }).location).toBe('');
    const kept = store.upsert('pantryItem', '', { name: 'Salt', location: 'Spice rack' });
    expect((kept.payload as { location: string }).location).toBe('Spice rack');
  });
});

describe('legacy demo migration', () => {
  beforeEach(() => localStorage.clear());

  it('drops demo-* outbox entries and provenance (E2E rejects non-UUID ids)', () => {
    localStorage.setItem('kc.recipes', JSON.stringify([]));
    localStorage.setItem(
      'kc.outbox',
      JSON.stringify([
        { id: 'demo-pasta', updatedAt: '2026-01-01T00:00:00.000Z', deviceId: 'd', entity: 'recipe', payload: { title: 'Edited demo' } },
        { id: 'a1b2c3d4-e5f6-7890-abcd-ef1234567890', updatedAt: '2026-01-01T00:00:00.000Z', deviceId: 'd', entity: 'recipe', payload: { title: 'User recipe' } },
      ]),
    );
    localStorage.setItem('kc.serverKnown', JSON.stringify({ 'recipe:demo-pasta': true, 'recipe:other': true }));
    const store = new Store();
    expect(store.state.outbox.map((e) => e.id)).toEqual(['a1b2c3d4-e5f6-7890-abcd-ef1234567890']);
    expect(store.state.serverKnown).toEqual({ 'recipe:other': true });
  });
});
