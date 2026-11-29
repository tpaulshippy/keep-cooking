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
      body: { name: 'Weekly', householdId: 'hh-demo', items: [{ name: 'apple pie' }] },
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
    // Dedupe by lowercase name: Apples (pantry) + applesauce (ingredient) are distinct,
    // but 'Apples' must appear exactly once.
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
});
