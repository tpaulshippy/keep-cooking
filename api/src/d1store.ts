import { drizzle } from 'drizzle-orm/d1';
import type { Role } from './auth';
import {
  MemoryStore,
  nowIso,
  newId,
  e2eIsNewer,
  decodePublicKeyB64,
  deviceKeysEqual,
  type Store,
  type Recipe,
  type ShoppingList,
  type PantryItem,
  type Plan,
  type Menu,
  type Membership,
  type Household,
  type DeviceKey,
} from './store';
import { envelopeHeader, type EncryptedEnvelope } from './e2e';
import type { AgentEnrollment } from './agent';
import { guessAisle } from './aisles';

// D1-backed store. Uses drizzle() for the connection (D1 via Drizzle) and
// parameterized raw SQL for queries — table/column names match
// packages/contracts/schema.sql exactly. All values are bound parameters;
// no string interpolation of user input. PII is never logged here.

type D1 = {
  prepare(query: string): {
    bind(...values: unknown[]): {
      all(): Promise<{ results: Record<string, unknown>[] }>;
      first(): Promise<Record<string, unknown> | null>;
      run(): Promise<unknown>;
    };
    all(): Promise<{ results: Record<string, unknown>[] }>;
  };
  batch?(stmts: unknown[]): Promise<unknown[]>;
};

function jparse<T>(s: unknown, fallback: T): T {
  if (typeof s !== 'string' || !s) return fallback;
  try {
    return JSON.parse(s) as T;
  } catch {
    return fallback;
  }
}

export class D1Store extends MemoryStore implements Store {
  private db: D1;
  private drizzleDb: ReturnType<typeof drizzle>;
  private hydrated = false;
  /**
   * E2E writes accepted into memory but not yet confirmed in D1 (persist
   * threw). Keyed hash -> id -> envelope. loadE2EHash() keeps these across
   * D1 reconciles so a wipe on another isolate can't drop a local write
   * that D1 never saw; everything else absent from D1 is dropped.
   */
  private e2eUnsaved = new Map<string, Map<string, EncryptedEnvelope>>();

  constructor(d1: D1) {
    super();
    this.db = d1;
    // D1 via Drizzle: the canonical connection object for the Worker.
    this.drizzleDb = drizzle(d1 as never);
    void this.drizzleDb;
  }

  /** Merge D1 rows into the in-memory maps (LWW per row). Safe to run per
   * request: D1 wins ties/newer; unpersisted memory rows (D1 unavailable)
   * are kept. Self-healing — no one-shot flag. */
  async hydrate(): Promise<void> {
    const q = async (sql: string) => (await this.db.prepare(sql).all()).results;
    // Snapshot memory rows so strictly-newer local writes survive the reload.
    const prev = {
      recipes: new Map(this.recipes),
      lists: new Map(this.lists),
      pantry: new Map(this.pantry),
      plans: new Map(this.plans),
      menus: new Map(this.menus),
    };
    try {
      const hh = await q('SELECT id, name FROM households');
      for (const h of hh) {
        this.households.set(String(h['id']), { id: String(h['id']), name: String(h['name'] ?? '') });
      }
      for (const m of await q('SELECT household_id, user_id, role FROM memberships')) {
        const hh = String(m['household_id']);
        const u = String(m['user_id']);
        this.memberships.set(`${hh}|${u}`, { householdId: hh, userId: u, role: String(m['role']) as Role });
      }
      await this.loadAgentEnrollments();
      const ingByRecipe = new Map<string, { id: string; recipeId: string; name: string; quantity: number | null; unit: string; display: string; position: number }[]>();
      for (const g of await q('SELECT id, recipe_id, name, quantity, unit, display, position FROM ingredients ORDER BY position')) {
        const rid = String(g['recipe_id']);
        if (!ingByRecipe.has(rid)) ingByRecipe.set(rid, []);
        ingByRecipe.get(rid)!.push({
          id: String(g['id']), recipeId: rid, name: String(g['name'] ?? ''),
          quantity: g['quantity'] == null ? null : Number(g['quantity']),
          unit: String(g['unit'] ?? ''), display: String(g['display'] ?? ''),
          position: Number(g['position'] ?? 0),
        });
      }
      const stepsByRecipe = new Map<string, { id: string; position: number; text: string; timers: { seconds: number; label: string }[]; recipeId: string }[]>();
      for (const s of await q('SELECT id, recipe_id, position, text, timers FROM steps ORDER BY position')) {
        const rid = String(s['recipe_id']);
        if (!stepsByRecipe.has(rid)) stepsByRecipe.set(rid, []);
        stepsByRecipe.get(rid)!.push({
          id: String(s['id']), position: Number(s['position'] ?? 0), text: String(s['text'] ?? ''),
          timers: jparse(s['timers'], []), recipeId: rid,
        });
      }
      for (const r of await q('SELECT * FROM recipes')) {
        const id = String(r['id']);
        this.recipes.set(id, {
          id,
          householdId: String(r['household_id'] ?? ''),
          title: String(r['title'] ?? ''),
          description: String(r['description'] ?? ''),
          servings: Number(r['servings'] ?? 4),
          prepMinutes: r['prep_minutes'] == null ? null : Number(r['prep_minutes']),
          cookMinutes: r['cook_minutes'] == null ? null : Number(r['cook_minutes']),
          totalMinutes: r['total_minutes'] == null ? null : Number(r['total_minutes']),
          rating: r['rating'] == null ? null : Number(r['rating']),
          isFavorite: Number(r['is_favorite'] ?? 0) === 1,
          difficulty: String(r['difficulty'] ?? ''),
          source: String(r['source'] ?? ''),
          sourceUrl: String(r['source_url'] ?? ''),
          categories: jparse<string[]>(r['categories'], []),
          cookbooks: jparse<string[]>(r['cookbooks'], []),
          notes: String(r['notes'] ?? ''),
          nutritionText: String(r['nutrition_text'] ?? ''),
          photoKeys: {
            original: String(r['photo_original'] ?? ''),
            large1024: String(r['photo_large1024'] ?? ''),
            thumb: String(r['photo_thumb'] ?? ''),
          },
          updatedAt: String(r['updated_at'] ?? ''),
          deviceId: String(r['device_id'] ?? ''),
          deleted: Number(r['deleted'] ?? 0) === 1,
          ingredients: ingByRecipe.get(id) ?? [],
          steps: stepsByRecipe.get(id) ?? [],
        });
      }
      const itemsByList = new Map<string, { id: string; name: string; quantity: string; aisle: string; barcode: string; notes: string; checked: boolean; recipeId: string | null }[]>();
      for (const it of await q('SELECT * FROM list_items')) {
        const lid = String(it['list_id']);
        if (!itemsByList.has(lid)) itemsByList.set(lid, []);
        const nm = String(it['name'] ?? '');
        const rawAisle = String(it['aisle'] ?? '');
        itemsByList.get(lid)!.push({
          id: String(it['id']), name: nm,
          quantity: String(it['quantity'] ?? ''),
          // Legacy rows predate inference: normalize blank aisle in memory
          // only (no write-back).
          aisle: rawAisle.trim() ? rawAisle : guessAisle(nm),
          barcode: String(it['barcode'] ?? ''),
          notes: String(it['notes'] ?? ''),
          checked: Number(it['checked'] ?? 0) === 1,
          recipeId: it['recipe_id'] == null ? null : String(it['recipe_id']),
        });
      }
      for (const l of await q('SELECT * FROM shopping_lists')) {
        const id = String(l['id']);
        this.lists.set(id, {
          id, entity: 'list', householdId: String(l['household_id'] ?? ''), name: String(l['name'] ?? ''),
          items: itemsByList.get(id) ?? [],
          updatedAt: String(l['updated_at'] ?? ''), deviceId: String(l['device_id'] ?? ''),
          deleted: Number(l['deleted'] ?? 0) === 1,
        });
      }
      for (const p of await q('SELECT * FROM pantry_items')) {
        const id = String(p['id']);
        const nm = String(p['name'] ?? '');
        const rawAisle = String(p['aisle'] ?? '');
        this.pantry.set(id, {
          id, entity: 'pantryItem', householdId: String(p['household_id'] ?? ''), name: nm,
          quantity: String(p['quantity'] ?? ''), location: String(p['location'] ?? ''),
          // Legacy rows predate inference: normalize blank aisle in memory
          // only (no write-back).
          aisle: rawAisle.trim() ? rawAisle : guessAisle(nm),
          expiresAt: p['expires_at'] == null ? null : String(p['expires_at']),
          lowThreshold: String(p['low_threshold'] ?? ''), barcode: String(p['barcode'] ?? ''),
          notes: String(p['notes'] ?? ''),
          inStock: p['in_stock'] == null ? true : Number(p['in_stock']) !== 0,
          boughtAt: p['bought_at'] == null ? null : String(p['bought_at']),
          updatedAt: String(p['updated_at'] ?? ''), deviceId: String(p['device_id'] ?? ''),
          deleted: Number(p['deleted'] ?? 0) === 1,
        });
      }
      for (const p of await q('SELECT * FROM plans')) {
        const id = String(p['id']);
        this.plans.set(id, {
          id, entity: 'plan', householdId: String(p['household_id'] ?? ''), date: String(p['date'] ?? ''),
          meal: String(p['meal'] ?? 'dinner'), recipeId: p['recipe_id'] == null ? null : String(p['recipe_id']),
          note: String(p['note'] ?? ''), servings: p['servings'] == null ? null : Number(p['servings']),
          updatedAt: String(p['updated_at'] ?? ''), deviceId: String(p['device_id'] ?? ''),
          deleted: Number(p['deleted'] ?? 0) === 1,
        });
      }
      for (const m of await q('SELECT * FROM menus')) {
        const id = String(m['id']);
        this.menus.set(id, {
          id, entity: 'menu', householdId: String(m['household_id'] ?? ''), name: String(m['name'] ?? ''),
          entries: jparse(m['entries'], []),
          updatedAt: String(m['updated_at'] ?? ''), deviceId: String(m['device_id'] ?? ''),
          deleted: Number(m['deleted'] ?? 0) === 1,
        });
      }
      // LWW merge: restore memory rows strictly newer than what D1 returned.
      const newer = <K, V extends { updatedAt: string }>(cur: Map<K, V>, old: Map<K, V>) => {
        for (const [id, row] of old) {
          const c = cur.get(id);
          if (!c || row.updatedAt > c.updatedAt) cur.set(id, row);
        }
      };
      newer(this.recipes, prev.recipes);
      newer(this.lists, prev.lists);
      newer(this.pantry, prev.pantry);
      newer(this.plans, prev.plans);
      newer(this.menus, prev.menus);
      // Device keys: D1 is the source of truth; merge rows into memory so a
      // fresh isolate sees enrollments. Isolated try/catch: pre-migration
      // DBs have no device_keys table and must not disturb the maps above.
      try {
        const drows = await q('SELECT device_id, public_key, display_name, created_at, revoked_at FROM device_keys');
        for (const r of drows) {
          const id = String(r['device_id'] ?? '');
          if (!id) continue;
          let bytes: Uint8Array;
          try {
            bytes = decodePublicKeyB64(String(r['public_key'] ?? ''));
          } catch {
            continue;
          }
          if (bytes.length !== 32) continue;
          const createdAt = String(r['created_at'] ?? nowIso());
          const mem = this.devices.get(id);
          if (!mem) {
            this.devices.set(id, {
              deviceId: id,
              publicKeyB64: String(r['public_key'] ?? ''),
              publicKey: bytes,
              displayName: r['display_name'] == null ? null : String(r['display_name']),
              createdAt,
              revokedAt: r['revoked_at'] == null ? null : String(r['revoked_at']),
            });
          }
        }
      } catch {
        // pre-migration DB: no device_keys table — memory fallback stays.
      }
      this.hydrated = true;
    } catch (e) {
      // Fresh DB (tables may not exist until migration runs): stay empty.
      console.error('[d1store-hydrate]', e instanceof Error ? e.message : e);
      this.hydrated = true;
    }
    // E2E blobs are NOT hydrated here: they load lazily per household hash
    // in loadE2EHash() (called by e2ePut/e2eList/e2eWipe), so one request
    // never pulls every household's ciphertext into memory.
  }

  private async persist(sql: string, ...params: unknown[]): Promise<void> {
    try {
      await this.db.prepare(sql).bind(...params).run();
    } catch {
      // Local dev without migrations applied: in-memory state still works.
    }
  }

  /** Delete child rows omitted from an update (recipes: ingredients/steps;
   *  lists: list_items). An empty keep-list deletes all children of the
   *  parent (NOT IN () is invalid SQL, so branch explicitly). */
  private async pruneChildren(table: string, parentCol: string, parentId: string, keepIds: string[]): Promise<void> {
    if (keepIds.length === 0) {
      await this.persist(`DELETE FROM ${table} WHERE ${parentCol} = ?`, parentId);
      return;
    }
    const placeholders = keepIds.map(() => '?').join(',');
    await this.persist(`DELETE FROM ${table} WHERE ${parentCol} = ? AND id NOT IN (${placeholders})`, parentId, ...keepIds);
  }

  override async ensureHousehold(id: string, name = id): Promise<Household> {
    const h = await super.ensureHousehold(id, name);
    await this.persist(
      'INSERT INTO households (id, name) VALUES (?, ?) ON CONFLICT(id) DO NOTHING',
      id, h.name,
    );
    return h;
  }
  override async setMembership(householdId: string, userId: string, role: Role): Promise<void> {
    await super.setMembership(householdId, userId, role);
    await this.persist(
      "INSERT INTO memberships (household_id, user_id, role) VALUES (?, ?, ?) ON CONFLICT(household_id, user_id) DO UPDATE SET role = excluded.role",
      householdId, userId, role,
    );
  }
  override async countMemberships(householdId: string): Promise<number> {
    try {
      const row = await this.db
        .prepare('SELECT COUNT(*) AS n FROM memberships WHERE household_id = ?')
        .bind(householdId)
        .first();
      const n = Number(row?.['n']);
      if (Number.isFinite(n)) return n;
    } catch {
      // D1 unreachable / pre-migration: memory fallback below.
    }
    return super.countMemberships(householdId);
  }

  // ---------- Device keys (D1 device_keys; memory fallback) ----------
  // D1 is the cross-isolate source of truth for no-clobber: the winner is
  // checked before the memory write, and the insert is DO NOTHING so a
  // concurrent winner with a different key keeps its row. A post-insert
  // re-read detects that lost race and surfaces 409.

  override async getDevice(deviceId: string): Promise<DeviceKey | null> {
    try {
      const row = await this.db
        .prepare('SELECT device_id, public_key, display_name, created_at, revoked_at FROM device_keys WHERE device_id = ?')
        .bind(deviceId)
        .first();
      if (row) {
        let bytes: Uint8Array;
        try {
          bytes = decodePublicKeyB64(String(row['public_key'] ?? ''));
        } catch {
          return super.getDevice(deviceId);
        }
        if (bytes.length !== 32) return super.getDevice(deviceId);
        const revokedAt = row['revoked_at'] == null ? null : String(row['revoked_at']);
        if (!this.devices.get(deviceId)) {
          this.devices.set(deviceId, {
            deviceId,
            publicKeyB64: String(row['public_key'] ?? ''),
            publicKey: bytes,
            displayName: row['display_name'] == null ? null : String(row['display_name']),
            createdAt: String(row['created_at'] ?? nowIso()),
            revokedAt,
          });
        }
        return { deviceId, publicKey: bytes, revokedAt };
      }
    } catch {
      // pre-migration DB or unreachable: memory fallback.
    }
    return super.getDevice(deviceId);
  }

  override async enrollDevice(input: { deviceId: string; publicKeyB64: string; displayName?: string }): Promise<{ deviceId: string; enrolledAt: string }> {
    // Cross-isolate no-clobber check against the D1 winner first.
    try {
      const row = await this.db
        .prepare('SELECT device_id, public_key, created_at FROM device_keys WHERE device_id = ?')
        .bind(input.deviceId)
        .first();
      if (row) {
        const storedB64 = String(row['public_key'] ?? '');
        let same = false;
        try {
          same = deviceKeysEqual(decodePublicKeyB64(storedB64), decodePublicKeyB64(input.publicKeyB64));
        } catch {
          // Malformed input: let super.enrollDevice raise the 400 below.
          return super.enrollDevice(input);
        }
        if (!same) {
          const err = new Error('device already enrolled with different key') as Error & { status: number };
          err.status = 409;
          throw err;
        }
        if (!this.devices.get(input.deviceId)) {
          try {
            const bytes = decodePublicKeyB64(storedB64);
            this.devices.set(input.deviceId, {
              deviceId: input.deviceId,
              publicKeyB64: storedB64,
              publicKey: bytes,
              displayName: input.displayName ?? null,
              createdAt: String(row['created_at'] ?? nowIso()),
              revokedAt: null,
            });
          } catch {
            // fall through to super for validation
          }
        }
        return { deviceId: input.deviceId, enrolledAt: String(row['created_at'] ?? nowIso()) };
      }
    } catch (e) {
      const status = (e as { status?: unknown } | null | undefined)?.status;
      if (status === 409) throw e;
      // D1 unreachable / pre-migration: memory fallback below.
    }
    const res = await super.enrollDevice(input);
    await this.persist(
      'INSERT INTO device_keys (device_id, public_key, display_name, created_at, revoked_at) VALUES (?, ?, ?, ?, NULL) ON CONFLICT(device_id) DO NOTHING',
      input.deviceId, input.publicKeyB64, input.displayName ?? null, res.enrolledAt,
    );
    // Lost-race detect: another isolate may have won with a different key
    // between our check and insert (DO NOTHING kept their row). Re-read the
    // winner; a different key is a 409. Missing table/unreachable: keep res.
    try {
      const win = await this.db
        .prepare('SELECT public_key FROM device_keys WHERE device_id = ?')
        .bind(input.deviceId)
        .first();
      if (win) {
        const winB64 = String(win['public_key'] ?? '');
        if (winB64 !== input.publicKeyB64) {
          let same = true;
          try {
            same = deviceKeysEqual(decodePublicKeyB64(winB64), decodePublicKeyB64(input.publicKeyB64));
          } catch {
            same = true; // unreadable winner: don't false-409 our own write
          }
          if (!same) {
            // Lost race: our key was rejected by D1's winner. Drop it from
            // the memory cache before surfacing 409 — otherwise a later D1
            // failure would fall back to the cache and authenticate a key
            // the enrollment rejected. Re-warm from the D1 winner instead.
            this.devices.delete(input.deviceId);
            try {
              await this.getDevice(input.deviceId);
            } catch {
              // Keep the cache cleared; the next read retries D1.
            }
            const err = new Error('device already enrolled with different key') as Error & { status: number };
            err.status = 409;
            throw err;
          }
        }
      }
    } catch (e) {
      const status = (e as { status?: unknown } | null | undefined)?.status;
      if (status === 409) throw e;
    }
    return res;
  }

  // Revoke: D1 UPDATE wins cross-isolate, memory mirrors. getDevice warms a
  // fresh isolate's memory from the D1 row first, so revoke works without a
  // prior hydrate. Idempotent: the write is first-write-wins via
  // COALESCE(revoked_at, ?) and the reported timestamp is re-read from D1,
  // so concurrent revokes all observe the original timestamp. A D1 failure
  // fails the request (500) instead of acking a local-only revoke as 200 —
  // except pre-migration DBs (no device_keys table), which keep the memory
  // fallback.
  override async revokeDevice(deviceId: string): Promise<{ deviceId: string; revokedAt: string } | null> {
    const known = await this.getDevice(deviceId);
    if (!known) return null;
    const revokedAt = known.revokedAt ?? nowIso();
    try {
      await this.db
        .prepare('UPDATE device_keys SET revoked_at = COALESCE(revoked_at, ?) WHERE device_id = ?')
        .bind(revokedAt, deviceId)
        .run();
    } catch (e) {
      if (e instanceof Error && /no such table/i.test(e.message)) {
        const mem = this.devices.get(deviceId);
        if (mem) mem.revokedAt = mem.revokedAt ?? revokedAt;
        return { deviceId, revokedAt: mem?.revokedAt ?? revokedAt };
      }
      // D1 persist failed: do not mark local-only state as revoked, do not
      // return 200 — surface the failure so the caller retries (500).
      throw e;
    }
    // Re-read the winner: COALESCE may have kept an older timestamp from a
    // concurrent isolate's revoke.
    const winner = await this.getDevice(deviceId);
    const finalTs = winner?.revokedAt ?? revokedAt;
    const mem = this.devices.get(deviceId);
    if (mem) mem.revokedAt = finalTs;
    return { deviceId, revokedAt: finalTs };
  }

  // ---------- key-only agent enrollments (#26; D1 agent_enrollments) ----------
  // Memory maps stay the read path; D1 is the durable copy loaded in
  // hydrate(). Unlike legacy rows, the enrollment write throws on D1
  // failure (only the pre-migration missing-table case falls back to
  // memory) and is applied to D1 before memory.

  override async agentEnroll(e: AgentEnrollment): Promise<AgentEnrollment> {
    // A verifier already bound to a different household hash is a 409
    // (unique verifier index in D1) — reject before touching D1 so a
    // conflicting write never lands in either store. Same-household reuse is
    // fine (token rotation re-enrolls the same hash with a new verifier).
    const clash = await this.agentGetByVerifier(e.verifier);
    if (clash && clash.householdHash !== e.householdHash) {
      const err = new Error('verifier is already bound to a different household hash') as Error & { status?: number };
      err.status = 409;
      throw err;
    }
    // D1 first (durable), then memory: a D1 failure surfaces (HTTP 500)
    // instead of acking an enrollment that never persisted. Only the
    // pre-migration "no such table" case falls back to memory-only. The
    // WHERE predicate keeps a stale rotation from overwriting a newer row
    // (same LWW rule as the E2E blob upsert).
    let res: unknown;
    try {
      res = await this.db
        .prepare(
          'INSERT INTO agent_enrollments (household_hash, household_id, verifier, updated_at) VALUES (?, ?, ?, ?) ON CONFLICT(household_hash) DO UPDATE SET household_id = excluded.household_id, verifier = excluded.verifier, updated_at = excluded.updated_at WHERE excluded.updated_at > agent_enrollments.updated_at',
        )
        .bind(e.householdHash, e.householdId, e.verifier, e.updatedAt)
        .run();
    } catch (err) {
      if (err instanceof Error && /no such table/i.test(err.message)) return super.agentEnroll(e);
      // A stale isolate skips the in-memory pre-check above (its maps don't
      // know the binding yet), so D1 raises the unique-constraint failure
      // instead. Map it to the documented 409 — a conflicting binding is a
      // client conflict, never a 500.
      if (err instanceof Error && /UNIQUE constraint failed: agent_enrollments\.(verifier|household_id)/i.test(err.message)) {
        const conflict = new Error('agent enrollment conflicts with an existing binding') as Error & { status?: number };
        conflict.status = 409;
        throw conflict;
      }
      throw err;
    }
    const changes = (res as { meta?: { changes?: unknown } } | null | undefined)?.meta?.changes;
    if (typeof changes === 'number' && changes === 0) {
      // A concurrent isolate's newer row won: reconcile memory to the D1
      // winner instead of staging the stale loser.
      const row = await this.db
        .prepare('SELECT household_hash, household_id, verifier, updated_at FROM agent_enrollments WHERE household_hash = ?')
        .bind(e.householdHash)
        .first();
      if (row && row['household_hash']) {
        return super.agentEnroll({
          householdHash: String(row['household_hash']),
          householdId: String(row['household_id'] ?? ''),
          verifier: String(row['verifier'] ?? ''),
          updatedAt: String(row['updated_at'] ?? ''),
        });
      }
    }
    return super.agentEnroll(e);
  }

  /** Load enrollments without re-persisting (hydrate path only). */
  async loadAgentEnrollments(): Promise<void> {
    let rows: Record<string, unknown>[];
    try {
      rows = (
        await this.db
          .prepare('SELECT household_hash, household_id, verifier, updated_at FROM agent_enrollments')
          .all()
      ).results;
    } catch {
      return; // pre-migration DB: memory fallback untouched
    }
    for (const r of rows) {
      const e: AgentEnrollment = {
        householdHash: String(r['household_hash'] ?? ''),
        householdId: String(r['household_id'] ?? ''),
        verifier: String(r['verifier'] ?? ''),
        updatedAt: String(r['updated_at'] ?? ''),
      };
      if (e.householdHash && e.householdId && e.verifier) await super.agentEnroll(e);
    }
  }

  /** Revoke one hash's enrollment: delete the D1 row, then clear the memory
   * indexes (D1 is durable, memory is the read path — both must forget the
   * old token or it keeps authenticating on some isolate). A missing table
   * (pre-migration DB) still clears memory so the token dies everywhere. */
  override async agentRevokeByHash(householdHash: string): Promise<boolean> {
    try {
      await this.db.prepare('DELETE FROM agent_enrollments WHERE household_hash = ?').bind(householdHash).run();
    } catch (e) {
      if (!(e instanceof Error) || !/no such table/i.test(e.message)) throw e;
    }
    return super.agentRevokeByHash(householdHash);
  }

  override async createRecipe(input: any, meta: { deviceId: string; id?: string; updatedAt?: string }): Promise<Recipe> {
    const r = await super.createRecipe(input, meta);
    await this.persist(
      'INSERT INTO recipes (id, household_id, title, description, servings, prep_minutes, cook_minutes, total_minutes, rating, is_favorite, difficulty, source, source_url, categories, cookbooks, notes, nutrition_text, photo_original, photo_large1024, photo_thumb, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0) ON CONFLICT(id) DO UPDATE SET title=excluded.title, description=excluded.description, servings=excluded.servings, prep_minutes=excluded.prep_minutes, cook_minutes=excluded.cook_minutes, total_minutes=excluded.total_minutes, rating=excluded.rating, is_favorite=excluded.is_favorite, difficulty=excluded.difficulty, source=excluded.source, source_url=excluded.source_url, categories=excluded.categories, cookbooks=excluded.cookbooks, notes=excluded.notes, nutrition_text=excluded.nutrition_text, photo_original=excluded.photo_original, photo_large1024=excluded.photo_large1024, photo_thumb=excluded.photo_thumb, updated_at=excluded.updated_at, device_id=excluded.device_id',
      r.id, r.householdId, r.title, r.description, r.servings, r.prepMinutes, r.cookMinutes, r.totalMinutes, r.rating,
      r.isFavorite ? 1 : 0,
      r.difficulty, r.source, r.sourceUrl, JSON.stringify(r.categories), JSON.stringify(r.cookbooks), r.notes, r.nutritionText,
      r.photoKeys.original, r.photoKeys.large1024, r.photoKeys.thumb, r.updatedAt, r.deviceId,
    );
    for (const g of r.ingredients) {
      await this.persist(
        'INSERT INTO ingredients (id, recipe_id, name, quantity, unit, display, position) VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, quantity=excluded.quantity, unit=excluded.unit, display=excluded.display, position=excluded.position',
        g.id, r.id, g.name, g.quantity, g.unit, g.display, g.position,
      );
    }
    for (const s of r.steps) {
      await this.persist(
        'INSERT INTO steps (id, recipe_id, position, text, timers) VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET position=excluded.position, text=excluded.text, timers=excluded.timers',
        s.id, r.id, s.position, s.text, JSON.stringify(s.timers),
      );
    }
    // Omitted children were deleted by the update: prune stale D1 rows so a
    // later hydrate can't resurrect them. Empty set deletes all children.
    await this.pruneChildren('ingredients', 'recipe_id', r.id, r.ingredients.map((g) => g.id));
    await this.pruneChildren('steps', 'recipe_id', r.id, r.steps.map((s) => s.id));
    return r;
  }
  override async deleteRecipe(id: string, deviceId: string): Promise<boolean> {
    const ok = await super.deleteRecipe(id, deviceId);
    if (ok) await this.persist('UPDATE recipes SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?', nowIso(), deviceId, id);
    return ok;
  }

  override async applyEnvelopeFull(env: { id: string; updatedAt: string; deviceId: string; deleted: boolean; entity: string; payload?: unknown }): Promise<void> {
    await super.applyEnvelopeFull(env as never);
    if (env.entity === 'list') {
      const row = this.lists.get(env.id);
      if (!row) return;
      await this.persist(
        'INSERT INTO shopping_lists (id, household_id, name, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, updated_at=excluded.updated_at, device_id=excluded.device_id, deleted=excluded.deleted',
        row.id, row.householdId, row.name, row.updatedAt, row.deviceId, row.deleted ? 1 : 0,
      );
      for (const it of row.items) {
        await this.persist(
          'INSERT INTO list_items (id, list_id, name, quantity, aisle, barcode, notes, checked, recipe_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET list_id=excluded.list_id, name=excluded.name, quantity=excluded.quantity, aisle=excluded.aisle, barcode=excluded.barcode, notes=excluded.notes, checked=excluded.checked, recipe_id=excluded.recipe_id',
          it.id, row.id, it.name, it.quantity, it.aisle, (it as { barcode?: string }).barcode ?? '', (it as { notes?: string }).notes ?? '', it.checked ? 1 : 0, it.recipeId,
        );
      }
      await this.pruneChildren('list_items', 'list_id', row.id, row.items.map((it) => it.id));
      return;
    }
    if (env.entity === 'pantryItem') {
      const row = this.pantry.get(env.id);
      if (!row) return;
      await this.persist(
        'INSERT INTO pantry_items (id, household_id, name, quantity, location, aisle, expires_at, low_threshold, barcode, notes, in_stock, bought_at, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, quantity=excluded.quantity, location=excluded.location, aisle=excluded.aisle, expires_at=excluded.expires_at, low_threshold=excluded.low_threshold, barcode=excluded.barcode, notes=excluded.notes, in_stock=excluded.in_stock, bought_at=excluded.bought_at, updated_at=excluded.updated_at, device_id=excluded.device_id, deleted=excluded.deleted',
        row.id, row.householdId, row.name, row.quantity, row.location, row.aisle ?? '', row.expiresAt, row.lowThreshold, row.barcode, (row as { notes?: string }).notes ?? '', (row as { inStock?: boolean }).inStock === false ? 0 : 1, (row as { boughtAt?: string | null }).boughtAt ?? null, row.updatedAt, row.deviceId, row.deleted ? 1 : 0,
      );
      return;
    }
    if (env.entity !== 'recipe') return;
    const row = this.recipes.get(env.id);
    if (!row) return;
    await this.persist(
      'INSERT INTO recipes (id, household_id, title, description, servings, prep_minutes, cook_minutes, total_minutes, rating, is_favorite, difficulty, source, source_url, categories, cookbooks, notes, nutrition_text, photo_original, photo_large1024, photo_thumb, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET title=excluded.title, description=excluded.description, servings=excluded.servings, prep_minutes=excluded.prep_minutes, cook_minutes=excluded.cook_minutes, total_minutes=excluded.total_minutes, rating=excluded.rating, is_favorite=excluded.is_favorite, difficulty=excluded.difficulty, source=excluded.source, source_url=excluded.source_url, categories=excluded.categories, cookbooks=excluded.cookbooks, notes=excluded.notes, nutrition_text=excluded.nutrition_text, photo_original=excluded.photo_original, photo_large1024=excluded.photo_large1024, photo_thumb=excluded.photo_thumb, updated_at=excluded.updated_at, device_id=excluded.device_id, deleted=excluded.deleted',
      row.id, row.householdId, row.title, row.description, row.servings, row.prepMinutes, row.cookMinutes, row.totalMinutes, row.rating,
      (row as { isFavorite?: boolean }).isFavorite ? 1 : 0,
      row.difficulty, row.source, row.sourceUrl, JSON.stringify(row.categories), JSON.stringify(row.cookbooks), row.notes, row.nutritionText,
      row.photoKeys.original, row.photoKeys.large1024, row.photoKeys.thumb, row.updatedAt, row.deviceId,
      row.deleted ? 1 : 0,
    );
    for (const g of row.ingredients) {
      await this.persist(
        'INSERT INTO ingredients (id, recipe_id, name, quantity, unit, display, position) VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET name=excluded.name, quantity=excluded.quantity, unit=excluded.unit, display=excluded.display, position=excluded.position',
        g.id, row.id, g.name, g.quantity, g.unit, g.display, g.position,
      );
    }
    for (const s of row.steps) {
      await this.persist(
        'INSERT INTO steps (id, recipe_id, position, text, timers) VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET position=excluded.position, text=excluded.text, timers=excluded.timers',
        s.id, row.id, s.position, s.text, JSON.stringify(s.timers),
      );
    }
    await this.pruneChildren('ingredients', 'recipe_id', row.id, row.ingredients.map((g) => g.id));
    await this.pruneChildren('steps', 'recipe_id', row.id, row.steps.map((s) => s.id));
  }

  override async createList(input: any, meta: { deviceId: string; id?: string; updatedAt?: string }): Promise<ShoppingList> {
    const l = await super.createList(input, meta);
    await this.persist(
      'INSERT INTO shopping_lists (id, household_id, name, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, 0) ON CONFLICT(id) DO UPDATE SET name=excluded.name, updated_at=excluded.updated_at, device_id=excluded.device_id',
      l.id, l.householdId, l.name, l.updatedAt, l.deviceId,
    );
    for (const it of l.items) {
      await this.persist(
        'INSERT INTO list_items (id, list_id, name, quantity, aisle, barcode, notes, checked, recipe_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET list_id=excluded.list_id, name=excluded.name, quantity=excluded.quantity, aisle=excluded.aisle, barcode=excluded.barcode, notes=excluded.notes, checked=excluded.checked, recipe_id=excluded.recipe_id',
        it.id, l.id, it.name, it.quantity, it.aisle, it.barcode ?? '', (it as { notes?: string }).notes ?? '', it.checked ? 1 : 0, it.recipeId,
      );
    }
    await this.pruneChildren('list_items', 'list_id', l.id, l.items.map((it) => it.id));
    return l;
  }
  override async deleteList(id: string, deviceId: string): Promise<boolean> {
    const ok = await super.deleteList(id, deviceId);
    if (ok) await this.persist('UPDATE shopping_lists SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?', nowIso(), deviceId, id);
    return ok;
  }

  override async createPantry(input: any, meta: { deviceId: string; id?: string; updatedAt?: string }): Promise<PantryItem> {
    const p = await super.createPantry(input, meta);
    await this.persist(
      'INSERT INTO pantry_items (id, household_id, name, quantity, location, aisle, expires_at, low_threshold, barcode, notes, in_stock, bought_at, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0) ON CONFLICT(id) DO UPDATE SET name=excluded.name, quantity=excluded.quantity, location=excluded.location, aisle=excluded.aisle, expires_at=excluded.expires_at, low_threshold=excluded.low_threshold, barcode=excluded.barcode, notes=excluded.notes, in_stock=excluded.in_stock, bought_at=excluded.bought_at, updated_at=excluded.updated_at, device_id=excluded.device_id',
      p.id, p.householdId, p.name, p.quantity, p.location, p.aisle ?? '', p.expiresAt, p.lowThreshold, p.barcode, p.notes ?? '', p.inStock === false ? 0 : 1, p.boughtAt ?? null, p.updatedAt, p.deviceId,
    );
    return p;
  }
  override async deletePantry(id: string, deviceId: string): Promise<boolean> {
    const ok = await super.deletePantry(id, deviceId);
    if (ok) await this.persist('UPDATE pantry_items SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?', nowIso(), deviceId, id);
    return ok;
  }

  override async createPlan(input: any, meta: { deviceId: string; id?: string; updatedAt?: string }): Promise<Plan> {
    const p = await super.createPlan(input, meta);
    await this.persist(
      'INSERT INTO plans (id, household_id, date, meal, recipe_id, note, servings, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 0) ON CONFLICT(id) DO UPDATE SET date=excluded.date, meal=excluded.meal, recipe_id=excluded.recipe_id, note=excluded.note, updated_at=excluded.updated_at, device_id=excluded.device_id',
      p.id, p.householdId, p.date, p.meal, p.recipeId, p.note, p.servings, p.updatedAt, p.deviceId,
    );
    return p;
  }
  override async deletePlan(id: string, deviceId: string): Promise<boolean> {
    const ok = await super.deletePlan(id, deviceId);
    if (ok) await this.persist('UPDATE plans SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?', nowIso(), deviceId, id);
    return ok;
  }

  override async createMenu(input: any, meta: { deviceId: string; id?: string; updatedAt?: string }): Promise<Menu> {
    const m = await super.createMenu(input, meta);
    await this.persist(
      'INSERT INTO menus (id, household_id, name, entries, updated_at, device_id, deleted) VALUES (?, ?, ?, ?, ?, ?, 0) ON CONFLICT(id) DO UPDATE SET name=excluded.name, entries=excluded.entries, updated_at=excluded.updated_at, device_id=excluded.device_id',
      m.id, m.householdId, m.name, JSON.stringify(m.entries), m.updatedAt, m.deviceId,
    );
    return m;
  }
  override async deleteMenu(id: string, deviceId: string): Promise<boolean> {
    const ok = await super.deleteMenu(id, deviceId);
    if (ok) await this.persist('UPDATE menus SET deleted = 1, updated_at = ?, device_id = ? WHERE id = ?', nowIso(), deviceId, id);
    return ok;
  }

  // ---------- E2E V1 blind blobs (D1 sync_blobs_v2; memory fallback) ----------
  // Ciphertext loads lazily per household hash — hydrate() never pulls the
  // whole table. Every E2E op first reconciles the in-memory bucket against
  // the D1 snapshot for that hash, so a DELETE wipe on another isolate is
  // observed here instead of resurrecting stale cache entries.

  /**
   * Merge the D1 snapshot for one hash into the memory bucket. D1 wins ties
   * and newer (parsed-timestamp LWW); strictly-newer memory wins survive.
   * Cached entries absent from D1 are dropped — unless they are unconfirmed
   * local writes (persist failed) that D1 never saw. Returns false when D1
   * is unreachable for blobs (pre-migration DB): callers keep the memory
   * fallback untouched.
   */
  private async loadE2EHash(hash: string): Promise<boolean> {
    let rows: Record<string, unknown>[];
    try {
      rows = (
        await this.db
          .prepare('SELECT id, header, ciphertext, updated_at FROM sync_blobs_v2 WHERE household_hash = ?')
          .bind(hash)
          .all()
      ).results;
    } catch {
      return false;
    }
    let bucket = this.e2eBlobs.get(hash);
    if (!bucket) {
      bucket = new Map();
      this.e2eBlobs.set(hash, bucket);
    }
    const unsaved = this.e2eUnsaved.get(hash);
    const seen = new Set<string>();
    for (const r of rows) {
      let header: Record<string, unknown>;
      try {
        header = JSON.parse(String(r['header'] ?? '{}')) as Record<string, unknown>;
      } catch {
        continue;
      }
      const env = { ...header, ciphertext: String(r['ciphertext'] ?? '') } as EncryptedEnvelope;
      if (!env.id || !env.updatedAt) continue;
      seen.add(env.id);
      const cur = bucket.get(env.id);
      if (!cur || e2eIsNewer(env.updatedAt, cur.updatedAt)) {
        bucket.set(env.id, env);
        // D1 caught up with a queued local write: confirmed.
        const u = unsaved?.get(env.id);
        if (u && !e2eIsNewer(u.updatedAt, env.updatedAt)) unsaved!.delete(env.id);
      }
    }
    for (const [id] of bucket) {
      if (seen.has(id)) continue;
      if (unsaved?.has(id)) continue; // unconfirmed local write survives
      bucket.delete(id); // wiped elsewhere: must not resurrect
    }
    return true;
  }

  /** E2E upsert that throws on D1 failure — no silent memory-only ack.
   * The ON CONFLICT predicate keeps a stale write from overwriting a newer
   * D1 winner lost to an interleaving isolate. Returns whether D1 holds our
   * row afterwards: false when the strict predicate matched zero rows (a
   * concurrent D1 winner rejected us). A missing table (pre-migration DB)
   * still falls back to memory-only (true). */
  private async persistE2EOrThrow(hash: string, env: EncryptedEnvelope): Promise<boolean> {
    let res: unknown;
    try {
      res = await this.db
        .prepare(
          'INSERT INTO sync_blobs_v2 (household_hash, id, header, ciphertext, updated_at) VALUES (?, ?, ?, ?, ?) ON CONFLICT(household_hash, id) DO UPDATE SET header = excluded.header, ciphertext = excluded.ciphertext, updated_at = excluded.updated_at WHERE excluded.updated_at > sync_blobs_v2.updated_at',
        )
        .bind(hash, env.id, JSON.stringify(envelopeHeader(env)), env.ciphertext, env.updatedAt)
        .run();
    } catch (e) {
      if (e instanceof Error && /no such table/i.test(e.message)) return true;
      throw e;
    }
    const changes = (res as { meta?: { changes?: unknown } } | null | undefined)?.meta?.changes;
    if (typeof changes === 'number') {
      if (changes > 0) return true;
      // Strict predicate matched zero rows: a concurrent D1 winner rejected
      // us. Pull it into memory so we stop staging the loser, and report
      // not-stored instead of the pre-persistence memory flag.
      await this.loadE2EHash(hash);
      return false;
    }
    // Bindings that don't surface affected-row meta (incl. test fakes):
    // confirm the winner with a fresh snapshot — loadE2EHash merges a
    // strictly-newer D1 row into memory over what we just staged.
    const reachable = await this.loadE2EHash(hash);
    if (!reachable) return true;
    const cur = this.e2eBlobs.get(hash)?.get(env.id);
    if (!cur) return false; // concurrently wiped: D1 does not hold our row
    if (cur !== env && e2eIsNewer(cur.updatedAt, env.updatedAt)) return false; // D1 winner is newer
    return true;
  }

  override async e2ePut(hash: string, env: EncryptedEnvelope): Promise<boolean> {
    await this.loadE2EHash(hash); // merge latest D1 winners before LWW
    const pending = this.e2eUnsaved.get(hash)?.get(env.id);
    const stored = await super.e2ePut(hash, env);
    // Identical retry of an unconfirmed write: super reports a tie (no
    // winner change), but D1 still needs the row — persist anyway.
    const retry = !stored && pending !== undefined && JSON.stringify(pending) === JSON.stringify(env);
    if (!stored && !retry) return false;
    let persisted: boolean;
    try {
      persisted = await this.persistE2EOrThrow(hash, env);
    } catch (e) {
      // Keep the memory copy so the write isn't silently lost, but surface
      // the failure to the caller (HTTP 500) instead of acking it. Keep the
      // newest pending envelope per ID so an older retry can't replace a
      // newer unconfirmed write.
      let m = this.e2eUnsaved.get(hash);
      if (!m) {
        m = new Map();
        this.e2eUnsaved.set(hash, m);
      }
      const prev = m.get(env.id);
      if (!prev || e2eIsNewer(env.updatedAt, prev.updatedAt)) m.set(env.id, env);
      throw e;
    }
    // A concurrent D1 winner rejected our upsert (strict predicate matched
    // zero rows): memory already reconciled to it above, so report
    // not-stored instead of the pre-persistence memory flag.
    if (!persisted) return false;
    this.e2eUnsaved.get(hash)?.delete(env.id);
    return stored;
  }

  override async e2eList(hash: string, since: string): Promise<EncryptedEnvelope[]> {
    await this.loadE2EHash(hash);
    return super.e2eList(hash, since);
  }

  override async e2eWipe(hash: string): Promise<number> {
    await this.loadE2EHash(hash); // reconcile so the count matches D1
    const n = this.e2eBlobs.get(hash)?.size ?? 0;
    try {
      await this.db.prepare('DELETE FROM sync_blobs_v2 WHERE household_hash = ?').bind(hash).run();
    } catch (e) {
      if (!(e instanceof Error) || !/no such table/i.test(e.message)) throw e;
      // Pre-migration DB: memory fallback.
    }
    this.e2eBlobs.delete(hash);
    this.e2eUnsaved.delete(hash);
    return n;
  }
}

export type { D1 };
export { newId };
