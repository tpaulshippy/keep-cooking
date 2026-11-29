import { describe, it, expect } from 'vitest';
import { guessAisle } from '../src/aisles';
import { makeApp, req } from './helpers';

describe('shop/pantry extras', () => {
  it('guessAisle maps snacks + unknown', () => {
    for (const n of ['chocolate bar', 'Potato Chips', 'cookies', 'CANDY canes']) {
      expect(guessAisle(n)).toBe('Snacks');
    }
    expect(guessAisle('milk')).toBe('Dairy');
    expect(guessAisle('frozen peas')).toBe('Frozen');
    expect(guessAisle('xqzt blorple')).toBe('Other');
    expect(guessAisle('')).toBe('Other');
  });

  it('guessAisle canonical taxonomy (frozen/dairy/snacks/seafood/meat/beverages/produce/baking/bakery/deli/canned/pasta/spices/dry/household)', () => {
    // Dairy wins over Snacks (chocolate milk → Dairy).
    expect(guessAisle('chocolate milk')).toBe('Dairy');
    expect(guessAisle('chocolate bars')).toBe('Snacks');
    expect(guessAisle('chocolate chip cookies')).toBe('Snacks');
    expect(guessAisle('potato chips')).toBe('Snacks');
    // Baking evaluated BEFORE Bakery.
    expect(guessAisle('frosting')).toBe('Baking');
    expect(guessAisle('cake mix')).toBe('Baking');
    expect(guessAisle('pizza dough')).toBe('Bakery');
    expect(guessAisle('frozen pizza')).toBe('Frozen');
    // Beverages evaluated BEFORE Produce.
    expect(guessAisle('orange juice')).toBe('Beverages');
    // Canned Goods exact name.
    expect(guessAisle('tomato paste')).toBe('Canned Goods');
    expect(guessAisle('canned beans')).toBe('Canned Goods');
    expect(guessAisle('spaghetti')).toBe('Pasta');
    expect(guessAisle('black pepper')).toBe('Spices');
    expect(guessAisle('bell pepper')).toBe('Produce');
    // \beggs?\b must not match eggplant.
    expect(guessAisle('eggplant')).toBe('Produce');
    // \bham\b must not match graham.
    expect(guessAisle('graham')).not.toBe('Meat');
    expect(guessAisle('graham')).toBe('Other');
  });

  it('pantry create defaults location to Pantry + auto-aisle', async () => {
    const { app } = await makeApp({ seed: false });
    const res = await req(app, 'POST', '/api/pantry', { body: { name: 'chocolate chip cookies', householdId: 'hh-demo' } });
    expect(res.status).toBe(201);
    const body = (await res.json()) as { location: string; aisle: string; barcode: string };
    expect(body.location).toBe('Pantry');
    expect(body.aisle).toBe('Snacks');
    expect(body.barcode).toBe('');
  });

  it('list create auto-fills aisle + barcode default', async () => {
    const { app } = await makeApp({ seed: false });
    const res = await req(app, 'POST', '/api/lists', {
      body: { name: 'Weekly', householdId: 'hh-demo', items: [{ name: 'cheddar cheese' }, { name: 'mystery', aisle: 'Custom', barcode: '123' }] },
    });
    expect(res.status).toBe(201);
    const body = (await res.json()) as { items: { name: string; aisle: string; barcode: string }[] };
    expect(body.items[0]!.aisle).toBe('Dairy');
    expect(body.items[0]!.barcode).toBe('');
    // Explicit values survive.
    expect(body.items[1]!.aisle).toBe('Custom');
    expect(body.items[1]!.barcode).toBe('123');
  });

  it('suggest prefix-matches + dedupes', async () => {
    const { app } = await makeApp({ seed: false });
    await req(app, 'POST', '/api/pantry', { body: { name: 'Apples', householdId: 'hh-demo' } });
    await req(app, 'POST', '/api/lists', {
      body: { name: 'Weekly', householdId: 'hh-demo', items: [{ name: 'apple pie' }, { name: 'apples' }] },
    });
    await req(app, 'POST', '/api/recipes', {
      body: { title: 'Apple Crisp', householdId: 'hh-demo', ingredients: [{ name: 'applesauce' }] },
    });
    const res = await req(app, 'GET', '/api/suggest?q=app&householdId=hh-demo&limit=10');
    expect(res.status).toBe(200);
    const { suggestions } = (await res.json()) as { suggestions: { name: string; source: string }[] };
    const names = suggestions.map((s) => s.name);
    expect(names).toContain('Apples');
    expect(names).toContain('apple pie');
    expect(names).toContain('applesauce');
    // Dedupe by lowercase name: Apples (pantry) + apples (list) collapse,
    // applesauce (ingredient) stays distinct — 'apples' appears exactly once.
    expect(names.filter((n) => n.toLowerCase() === 'apples')).toHaveLength(1);
    expect(names).toEqual([...names].sort((a, b) => a.localeCompare(b)));
  });

  it('by-barcode returns matching pantry items', async () => {
    const { app } = await makeApp({ seed: false });
    await req(app, 'POST', '/api/pantry', { body: { name: 'Oats', barcode: '1234567890123', householdId: 'hh-demo' } });
    const hit = await req(app, 'GET', '/api/pantry/by-barcode?barcode=1234567890123&householdId=hh-demo');
    expect(hit.status).toBe(200);
    expect(((await hit.json()) as { name: string }[]).map((p) => p.name)).toContain('Oats');
    const miss = await req(app, 'GET', '/api/pantry/by-barcode?barcode=0000000000000&householdId=hh-demo');
    expect(miss.status).toBe(200);
    expect(await miss.json()).toEqual([]);
  });

  it('products/lookup hits local pantry history first', async () => {
    const { app } = await makeApp({ seed: false });
    await req(app, 'POST', '/api/pantry', { body: { name: 'Local Beans', barcode: '9990001112223', householdId: 'hh-demo' } });
    const res = await req(app, 'GET', '/api/products/lookup?barcode=9990001112223');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ barcode: '9990001112223', name: 'Local Beans', brand: '', source: 'pantry' });
  });

  it('suggest requires no household leak across households', async () => {
    const { app } = await makeApp({ seed: false });
    await req(app, 'POST', '/api/pantry', { body: { name: 'Zucchini Bread', householdId: 'hh-other' } });
    const res = await req(app, 'GET', '/api/suggest?q=zuc&householdId=hh-demo');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ suggestions: [] });
  });

  it('list + pantry notes/inStock/boughtAt round-trip', async () => {
    const { app } = await makeApp({ seed: false });
    const lr = await req(app, 'POST', '/api/lists', {
      body: { name: 'Weekly', householdId: 'hh-demo', items: [{ name: 'milk', notes: 'oat if possible' }] },
    });
    expect(lr.status).toBe(201);
    const list = (await lr.json()) as { id: string; items: { id: string; notes: string }[] };
    expect(list.items[0]!.notes).toBe('oat if possible');
    const pr = await req(app, 'POST', '/api/pantry', {
      body: { name: 'flour', householdId: 'hh-demo', notes: 'bread flour', inStock: false, boughtAt: '2026-11-01' },
    });
    expect(pr.status).toBe(201);
    const pantry = (await pr.json()) as { id: string; notes: string; inStock: boolean; boughtAt: string };
    expect(pantry.notes).toBe('bread flour');
    expect(pantry.inStock).toBe(false);
    expect(pantry.boughtAt).toBe('2026-11-01');
    // Defaults: notes→'', inStock→true, boughtAt→null.
    const dflt = await req(app, 'POST', '/api/pantry', { body: { name: 'sugar', householdId: 'hh-demo' } });
    expect(dflt.status).toBe(201);
    expect(await dflt.json()).toMatchObject({ notes: '', inStock: true, boughtAt: null });
  });

  it('updateList/updatePantry preserve omitted optional fields but honor explicit clears', async () => {
    const { app, store } = await makeApp({ seed: false });
    const created = await store.createList(
      { name: 'Weekly', householdId: 'hh-demo', items: [{ name: 'milk', quantity: '2', barcode: 'B1', notes: 'keep', checked: true }] },
      { deviceId: 'test-device' },
    );
    const itemId = created.items[0]!.id;
    // Older client omits quantity/barcode/notes/checked/recipeId: they survive.
    const kept = await store.updateList(created.id, { name: 'Weekly', householdId: 'hh-demo', items: [{ id: itemId, name: 'milk' }] }, { deviceId: 'test-device' });
    expect(kept!.items[0]).toMatchObject({ quantity: '2', barcode: 'B1', notes: 'keep', checked: true });
    // Explicit '' clears (aisle '' still re-guesses).
    const cleared = await store.updateList(
      created.id,
      { name: 'Weekly', householdId: 'hh-demo', items: [{ id: itemId, name: 'milk', barcode: '', notes: '', aisle: '' }] },
      { deviceId: 'test-device' },
    );
    expect(cleared!.items[0]!.barcode).toBe('');
    expect(cleared!.items[0]!.notes).toBe('');
    expect(cleared!.items[0]!.aisle).toBe('Dairy');
    const p = await store.createPantry(
      { name: 'flour', householdId: 'hh-demo', location: 'Shelf A', notes: 'keep', inStock: false, boughtAt: '2026-11-01' },
      { deviceId: 'test-device' },
    );
    const pKept = await store.updatePantry(p.id, { name: 'flour', householdId: 'hh-demo' }, { deviceId: 'test-device' });
    expect(pKept).toMatchObject({ location: 'Shelf A', notes: 'keep', inStock: false, boughtAt: '2026-11-01' });
  });

  it('suggest dedup merges missing aisle/barcode (first source wins)', async () => {
    const { store } = await makeApp({ seed: false });
    await store.createPantry({ name: 'Milk', householdId: 'hh-demo' }, { deviceId: 'd' });
    await store.createList({ name: 'W', householdId: 'hh-demo', items: [{ name: 'milk', barcode: 'L1' }] }, { deviceId: 'd' });
    const out = await store.suggestNames('mil', 'hh-demo', 10);
    const hit = out.find((s) => s.name.toLowerCase() === 'milk')!;
    expect(hit.source).toBe('pantry');
    expect(hit.aisle).toBe('Dairy');
    expect(hit.barcode).toBe('L1');
  });
});
