// localStorage persistence: recipes, plans, menus, lists, pantry.
// Outbox queue of SyncEnvelopes; LWW merge + tombstones.
// Matches the native SyncEngine semantics (see apps/ios/Sync/SyncEngine.swift
// mergeOutcome): last-writer-wins on updatedAt, ties take the incoming
// (remote) envelope, identical same-device replays are no-ops, tombstones
// win. Local upserts bypass merge (the local write is authoritative).

export type EntityKind = 'recipe' | 'list' | 'pantryItem' | 'plan' | 'menu';

export interface SyncEnvelope<T = unknown> {
  id: string;
  updatedAt: string; // ISO
  deviceId: string;
  deleted?: boolean;
  entity: EntityKind;
  payload: T;
}

export type CollectionKey = 'recipes' | 'plans' | 'menus' | 'lists' | 'pantry';

/** Default pantry location for new items (shown first in the picker). */
export const DEFAULT_PANTRY_LOCATION = 'Pantry';

const LS_PREFIX = 'kc.';
const OUTBOX_KEY = `${LS_PREFIX}outbox`;

export interface StoreState {
  recipes: SyncEnvelope[];
  plans: SyncEnvelope[];
  menus: SyncEnvelope[];
  lists: SyncEnvelope[];
  pantry: SyncEnvelope[];
  outbox: SyncEnvelope[];
  /**
   * Local-create provenance: `${entity}:${id}` for every id ever observed
   * from the server (pull or push echo). Persisted so an app reload can't
   * mistake a previously-pulled record for a purely local create. Local
   * upserts/removes never add entries. Used by the push path to tell "the
   * server never had this id" (safe to create) from "the server had it and
   * no longer does" (remote deletion — honor it, don't recreate).
   */
  serverKnown: Record<string, true>;
}

function load<T>(key: string, fallback: T): T {
  try {
    const raw = localStorage.getItem(LS_PREFIX + key);
    if (!raw) return fallback;
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

function save(key: string, value: unknown): void {
  try {
    localStorage.setItem(LS_PREFIX + key, JSON.stringify(value));
  } catch { /* quota/privacy: keep in-memory only */ }
}

export function deviceId(): string {
  let id: string | null = null;
  try {
    id = localStorage.getItem('kc.deviceId');
  } catch { /* ignore */ }
  if (!id) {
    id = crypto.randomUUID();
    try {
      localStorage.setItem('kc.deviceId', id);
    } catch { /* ignore */ }
  }
  return id;
}

/**
 * LWW: incoming wins if newer, or on tie (remote-wins, matching the native
 * SyncEngine tie-break for deterministic convergence). The one exception is
 * an identical same-device replay (same deviceId + deleted flag at the same
 * timestamp): keep stored so a same-millisecond local re-apply can't clobber.
 * Either branch is a content no-op for a true identical replay.
 */
export function lwwMerge<T>(stored: SyncEnvelope<T> | undefined, incoming: SyncEnvelope<T>): SyncEnvelope<T> {
  if (!stored) return incoming;
  const s = Date.parse(stored.updatedAt);
  const n = Date.parse(incoming.updatedAt);
  if (n > s) return incoming;
  if (n < s) return stored;
  if (incoming.deviceId === stored.deviceId && incoming.deleted === stored.deleted) return stored;
  return incoming; // tie: remote wins
}

export function mergeInto<T>(collection: SyncEnvelope<T>[], incoming: SyncEnvelope<T>): SyncEnvelope<T>[] {
  const idx = collection.findIndex((e) => e.id === incoming.id);
  if (idx === -1) return [...collection, incoming];
  const winner = lwwMerge(collection[idx], incoming);
  const next = [...collection];
  next[idx] = winner;
  return next;
}

/** Visible records (tombstones filtered). */
export function visible<T>(collection: SyncEnvelope<T>[]): SyncEnvelope<T>[] {
  return collection.filter((e) => !e.deleted);
}

/** Flat contract seed file: envelope fields up front, recipe fields flat. */
interface ContractSeedFile {
  default: {
    id: string;
    updatedAt: string;
    deviceId: string;
    entity: string;
    deleted?: boolean;
    [k: string]: unknown;
  };
}

function seedRecipes(): SyncEnvelope[] {
  // Single source of truth with iOS (SeedLoader) and Android (assets/seed):
  // frozen contract envelopes in packages/contracts/seed/recipe-*.json.
  // Flat SyncEnvelope-flavoured recipe objects — split into the store's
  // {envelope, payload} shape here. Frozen ids/updatedAts are kept so all
  // three clients demo identical data (and converge if ever synced).
  const mods = import.meta.glob<ContractSeedFile>(
    '../../../packages/contracts/seed/recipe-*.json', { eager: true },
  );
  return Object.values(mods)
    .map((m) => m.default)
    .filter((s) => s.entity === 'recipe' && !s.deleted)
    .sort((a, b) => a.id.localeCompare(b.id))
    .map((s) => {
      const { id, updatedAt, deviceId, entity, ...payload } = s;
      void entity;
      return { id, updatedAt, deviceId, entity: 'recipe', payload } as SyncEnvelope;
    });
}

export class Store {
  state: StoreState;

  constructor() {
    const stored = load<SyncEnvelope[]>('recipes', []);
    // One-time migration from the 3 hardcoded web demos (demo-pasta,
    // demo-tacos, demo-soup) to the 15 frozen contract seeds: installs that
    // persisted the legacy demos would otherwise keep them forever via the
    // non-empty check below. Match any `demo-` id for safety, drop those
    // envelopes, keep user records, and union in missing contract seeds.
    let recipes: SyncEnvelope[];
    let migrated = false;
    if (stored.some((e) => e.id.startsWith('demo-'))) {
      const seeds = seedRecipes();
      const kept = stored.filter((e) => !e.id.startsWith('demo-'));
      const ids = new Set(kept.map((e) => e.id));
      recipes = [...kept, ...seeds.filter((s) => !ids.has(s.id))];
      migrated = true;
    } else {
      // Fresh installs start empty — contract seeds are opt-in via the
      // empty-state "Load demo recipes" button (loadDemoSeeds), never
      // auto-loaded. Parity with iOS/Android.
      recipes = stored;
    }
    this.state = {
      recipes,
      plans: load<SyncEnvelope[]>('plans', []),
      menus: load<SyncEnvelope[]>('menus', []),
      lists: load<SyncEnvelope[]>('lists', []),
      pantry: load<SyncEnvelope[]>('pantry', []),
      outbox: load<SyncEnvelope[]>('outbox', []),
      serverKnown: load<Record<string, true>>('serverKnown', {}),
    };
    if (!stored.length || migrated) save('recipes', this.state.recipes);
    // The legacy demos are gone from records above; their queued edits
    // must go too. E2E batches reject non-UUID ids outright, so one stale
    // `demo-*` envelope would 400 the whole push (and its base record no
    // longer exists to reconcile against). Provenance keys go with them.
    const keptOutbox = this.state.outbox.filter((e) => !e.id.startsWith('demo-'));
    if (keptOutbox.length !== this.state.outbox.length) {
      this.state.outbox = keptOutbox;
      save('outbox', this.state.outbox);
    }
    let pruned = false;
    for (const k of Object.keys(this.state.serverKnown)) {
      if (/:demo-/.test(k)) {
        delete this.state.serverKnown[k];
        pruned = true;
      }
    }
    if (pruned) save('serverKnown', this.state.serverKnown);
  }

  private persist(): void {
    save('recipes', this.state.recipes);
    save('plans', this.state.plans);
    save('menus', this.state.menus);
    save('lists', this.state.lists);
    save('pantry', this.state.pantry);
    save('outbox', this.state.outbox);
    save('serverKnown', this.state.serverKnown);
  }

  /**
   * Opt-in demo content for the empty-state button. Unions the frozen
   * contract seeds with existing records; user-deleted demos (tombstones)
   * are revived with a fresh timestamp so the revive beats the deletion.
   * Routed through upsert so revives enqueue for sync. Returns recipes added.
   */
  loadDemoSeeds(): number {
    let added = 0;
    for (const s of seedRecipes()) {
      const cur = this.state.recipes.find((e) => e.id === s.id);
      if (cur && !cur.deleted) continue;
      this.upsert('recipe', s.id, s.payload);
      added++;
    }
    return added;
  }

  collectionKey(entity: EntityKind): CollectionKey {
    switch (entity) {
      case 'recipe': return 'recipes';
      case 'plan': return 'plans';
      case 'menu': return 'menus';
      case 'list': return 'lists';
      case 'pantryItem': return 'pantry';
    }
  }

  /** Local upsert: stamps updatedAt/deviceId, replaces the local record, enqueues outbox. */
  upsert(entity: EntityKind, id: string, payload: unknown): SyncEnvelope {
    let body = payload;
    // New pantry items default to the 'Pantry' location (never overwrite an
    // explicit location, including an intentional blank on edit).
    if (entity === 'pantryItem' && body !== null && typeof body === 'object' && !Array.isArray(body)) {
      const rec = body as Record<string, unknown>;
      if (rec.location === undefined) {
        body = { ...rec, location: DEFAULT_PANTRY_LOCATION };
      }
    }
    const env: SyncEnvelope = {
      id: id || crypto.randomUUID(),
      updatedAt: new Date().toISOString(),
      deviceId: deviceId(),
      entity,
      payload: body,
    };
    this.replaceLocal(env);
    this.state.outbox = [...this.state.outbox, env];
    this.persist();
    return env;
  }

  /** Local delete: writes a tombstone envelope (LWW-compatible). */
  remove(entity: EntityKind, id: string): SyncEnvelope {
    const env: SyncEnvelope = {
      id, updatedAt: new Date().toISOString(), deviceId: deviceId(), deleted: true, entity, payload: {},
    };
    this.replaceLocal(env);
    this.state.outbox = [...this.state.outbox, env];
    this.persist();
    return env;
  }

  /** Authoritative local write: replaces the matching record (or appends). */
  private replaceLocal(env: SyncEnvelope): void {
    const key = this.collectionKey(env.entity);
    const col = this.state[key] as SyncEnvelope[];
    const idx = col.findIndex((e) => e.id === env.id);
    this.state[key] = (idx === -1 ? [...col, env] : col.map((e, i) => (i === idx ? env : e))) as never;
  }

  /** True if this id was ever observed from the server (pull or push echo). */
  isServerKnown(entity: EntityKind, id: string): boolean {
    return this.state.serverKnown[`${entity}:${id}`] === true;
  }

  /** Apply a remote envelope (pull): LWW merge, no outbox enqueue. When the
   * remote wins, queued local revisions of the same record at-or-before its
   * timestamp are superseded — drop them so the next push can't overwrite the
   * just-applied winner. Newer local edits are always retained.
   * Push echoes pass { pruneSuperseded: false }: the push drains what it sent
   * explicitly, and the server's fresh timestamp must not strand newer queued
   * revisions the echo doesn't confirm. */
  applyRemote(env: SyncEnvelope, opts?: { pruneSuperseded?: boolean }): void {
    const key = this.collectionKey(env.entity);
    const col = this.state[key] as SyncEnvelope[];
    const merged = mergeInto(col, env);
    this.state[key] = merged as never;
    // Provenance regardless of the merge outcome: the server had this id at
    // some point, so a later update-404 for it means remote deletion, not a
    // never-pushed local create. (Push echoes also land here; they trivially
    // describe server-held ids.)
    this.state.serverKnown[`${env.entity}:${env.id}`] = true;
    if (opts?.pruneSuperseded === false) {
      this.persist();
      return;
    }
    if (merged.some((e) => e === env)) {
      const remoteTs = Date.parse(env.updatedAt);
      this.state.outbox = this.state.outbox.filter(
        (e) =>
          !(e.entity === env.entity && e.id === env.id && Date.parse(e.updatedAt) <= remoteTs),
      );
    }
    this.persist();
  }

  /**
   * Drain outbox by envelope identity (id + updatedAt). A newer unsent edit
   * to the same record is a different identity and is retained.
   */
  drainOutbox(acked: Pick<SyncEnvelope, 'id' | 'updatedAt'>[]): SyncEnvelope[] {
    const keys = new Set(acked.map((e) => `${e.id}|${e.updatedAt}`));
    const drained = this.state.outbox.filter((e) => keys.has(`${e.id}|${e.updatedAt}`));
    this.state.outbox = this.state.outbox.filter((e) => !keys.has(`${e.id}|${e.updatedAt}`));
    this.persist();
    return drained;
  }

  /**
   * Reconcile a local record with the server's create response (the server
   * assigns its own id): drop the local duplicate, apply the server record,
   * and rewrite pending outbox revisions to the server id so follow-up edits
   * update instead of re-creating.
   */
  reconcileLocalId(localId: string, server: SyncEnvelope, opts?: { pruneSuperseded?: boolean }): void {
    if (server.id !== localId) {
      const key = this.collectionKey(server.entity);
      this.state[key] = (this.state[key] as SyncEnvelope[]).filter((e) => e.id !== localId) as never;
      this.state.outbox = this.state.outbox.map((e) =>
        e.id === localId ? { ...e, id: server.id } : e,
      );
    }
    this.applyRemote(server, opts);
  }

  clearAll(): void {
    this.state = { recipes: [], plans: [], menus: [], lists: [], pantry: [], outbox: [], serverKnown: {} };
    this.persist();
  }
}
