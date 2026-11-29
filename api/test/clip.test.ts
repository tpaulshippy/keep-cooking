import { describe, it, expect } from 'vitest';
import { clipRecipe, parseJsonLd, parseReader, parseCaption } from '../src/clip';
import { clipRequestSchema } from '../src/zod';
import { makeApp, req } from './helpers';

// 12 representative fixtures for CLIP_TEST_REPORT.md.
// fetchStub serves the fixture HTML per URL (no network in tests).
const JSONLD = (name: string, extra = '') => `<!doctype html><html><head><title>${name}</title>
<script type="application/ld+json">{"@context":"https://schema.org","@type":"Recipe","name":"${name}","recipeYield":"4 servings","recipeIngredient":["1 lb salmon","2 tbsp miso"],"recipeInstructions":[{"@type":"HowToStep","text":"Broil 8-10 min."}]}${extra}</script>
</head><body><h1>${name}</h1></body></html>`;

const READER = (title: string) => `<!doctype html><html><head><title>${title}</title></head><body>
<h1>${title}</h1><ul><li>2 cups flour</li><li>1 tsp salt</li><li>3 eggs</li></ul>
<p>Mix everything together.</p><p>Bake at 350F for 30 minutes.</p></body></html>`;

export const CLIP_FIXTURES = [
  { url: 'https://example.com/miso-salmon', html: JSONLD('Weeknight Miso Salmon'), expect: 'jsonld', pass: true },
  { url: 'https://www.allrecipes.com/recipe/12345/best-lasagna', html: JSONLD('Best Lasagna').replace('"@type":"Recipe"', '"@type":["Recipe"]'), expect: 'jsonld', pass: true },
  { url: 'https://www.foodnetwork.com/recipes/weeknight-tacos-1', html: JSONLD('Weeknight Tacos'), expect: 'jsonld', pass: true },
  { url: 'https://www.bbcgoodfood.com/recipes/chicken-curry', html: JSONLD('Chicken Curry'), expect: 'jsonld', pass: true },
  { url: 'https://example.com/no-jsonld-tomato-soup', html: READER('No-Fuss Tomato Soup'), expect: 'reader', pass: true },
  { url: 'https://example.com/grandma-casserole', html: READER('Grandma Casserole'), expect: 'reader', pass: true },
  { url: undefined, caption: 'Gochujang Noodles\n2 packs ramen\n1 tbsp gochujang\nBoil noodles 3 min.\nToss and serve.', expect: 'caption', pass: true },
  { url: undefined, caption: '5-min Pesto Eggs 🍳\n2 eggs\n1 tbsp pesto\nFry eggs, top with pesto.', expect: 'caption', pass: true },
  { url: undefined, caption: 'Meal-prep burrito bowls (from video description)\n1 cup rice\n1 can black beans\nCook rice. Assemble bowls.', expect: 'caption', pass: true },
  { url: undefined, caption: 'OCR from cookbook photo\nCream of Mushroom\n8 oz mushrooms\n2 cups cream\nSimmer 20 minutes.', expect: 'caption', pass: true },
  // Expected failures: JS/login walls with no parseable markup and no caption.
  { url: 'https://www.tiktok.com/@chef/video/7392011111111111111', html: '<html><head></head><body><div id="app"></div></body></html>', expect: 'caption', pass: false },
  { url: 'https://www.instagram.com/p/ABC123xyz/', html: '<html><head><title>Login • Instagram</title></head><body>login wall</body></html>', expect: 'caption', pass: false },
] as const;

function stubFetch(map: Map<string, string>) {
  return async (url: string | URL | Request) => {
    const u = String(url);
    const html = map.get(u) ?? '';
    return new Response(html, { headers: { 'content-type': 'text/html' } });
  };
}

describe('clip pipeline (12 fixtures)', () => {
  const htmlMap = new Map(CLIP_FIXTURES.filter((f) => f.url && 'html' in f).map((f) => [f.url as string, (f as { html: string }).html]));
  for (const [i, f] of CLIP_FIXTURES.entries()) {
    it(`fixture ${i + 1}: ${f.url ?? 'caption-only'}`, async () => {
      const r = await clipRecipe({
        url: f.url,
        caption: 'caption' in f ? (f as { caption: string }).caption : undefined,
        fetchFn: stubFetch(htmlMap) as typeof fetch,
      });
      if (f.pass) {
        expect(r.strategy).toBe(f.expect);
        expect(r.recipe.title.length).toBeGreaterThan(0);
        if (f.expect !== 'caption' || true) {
          expect(r.recipe.ingredients.length + r.recipe.steps.length).toBeGreaterThan(0);
        }
        if (f.expect === 'jsonld') expect(r.confidence).toBeGreaterThanOrEqual(0.9);
      } else {
        // Graceful degradation: caption fallback with warnings, low confidence.
        expect(r.strategy).toBe('caption');
        expect(r.confidence).toBeLessThanOrEqual(0.45);
        expect(r.warnings.length).toBeGreaterThan(0);
      }
    });
  }

  it('unit: parseJsonLd handles @graph', () => {
    const html = `<html><head><script type="application/ld+json">{"@graph":[{"@type":"WebSite","name":"x"},{"@type":"Recipe","name":"Graph Pie","recipeIngredient":["1 crust"],"recipeInstructions":["Bake."]}]}</script></head></html>`;
    const r = parseJsonLd(html, 'https://example.com/pie');
    expect(r?.strategy).toBe('jsonld');
    expect(r?.recipe.title).toBe('Graph Pie');
  });

  it('unit: parseReader returns null without title', () => {
    expect(parseReader('<html><body>no headings</body></html>')).toBeNull();
  });

  it('unit: parseCaption empty -> warnings', () => {
    const r = parseCaption('');
    expect(r.warnings.length).toBeGreaterThan(0);
    expect(r.confidence).toBeLessThanOrEqual(0.45);
  });

  it('POST /clip with caption (no network)', async () => {
    const { app } = await makeApp();
    const res = await req(app, 'POST', '/api/clip', {
      body: { caption: 'Gochujang Noodles\n2 packs ramen\nBoil 3 min.' },
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as { strategy: string; recipe: { title: string } };
    expect(body.strategy).toBe('caption');
    expect(body.recipe.title).toBe('Gochujang Noodles');
  });

  it('POST /clip requires url or caption', async () => {
    const { app } = await makeApp();
    const res = await req(app, 'POST', '/api/clip', { body: {} });
    expect(res.status).toBe(400);
  });

  it('POST /clip caption-only with source:text -> 200 + strategy caption', async () => {
    const { app } = await makeApp();
    const res = await req(app, 'POST', '/api/clip', {
      body: { caption: 'Pasted Weeknight Pasta\n2 cups pasta\n1 cup sauce\nBoil pasta. Add sauce.', source: 'text' },
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as { strategy: string; recipe: { title: string } };
    expect(body.strategy).toBe('caption');
    expect(body.recipe.title).toBe('Pasted Weeknight Pasta');
  });

  it('POST /clip caption-only with source:photo -> 200 + strategy caption', async () => {
    const { app } = await makeApp();
    const res = await req(app, 'POST', '/api/clip', {
      body: { caption: 'Photo transcript soup\n8 oz mushrooms\n2 cups cream\nSimmer 20 minutes.', source: 'photo' },
    });
    expect(res.status).toBe(200);
    const body = (await res.json()) as { strategy: string; recipe: { title: string } };
    expect(body.strategy).toBe('caption');
    expect(body.recipe.title).toBe('Photo transcript soup');
  });

  it('clipRequestSchema accepts source text/photo, still requires url or caption', async () => {
    expect(clipRequestSchema.safeParse({ caption: 'a\nb', source: 'text' }).success).toBe(true);
    expect(clipRequestSchema.safeParse({ caption: 'a\nb', source: 'photo' }).success).toBe(true);
    expect(
      clipRequestSchema.safeParse({ url: 'https://example.com/x', caption: 'a\nb', source: 'text' }).success,
    ).toBe(true);
    expect(clipRequestSchema.safeParse({ source: 'text' }).success).toBe(false);
    expect(clipRequestSchema.safeParse({ source: 'bogus', caption: 'a' }).success).toBe(false);
  });

  it('url+caption still works (url wins via stubbed fetch)', async () => {
    const htmlMap = new Map([[CLIP_FIXTURES[0]!.url as string, JSONLD('Weeknight Miso Salmon')]]);
    const r = await clipRecipe({
      url: CLIP_FIXTURES[0]!.url as string,
      caption: 'Fallback caption\n2 eggs\nFry.',
      fetchFn: stubFetch(htmlMap) as typeof fetch,
    });
    expect(r.strategy).toBe('jsonld');
    expect(r.recipe.title).toBe('Weeknight Miso Salmon');
  });
});

const PANCAKE_CLEAN = `Pancakes
1 large egg
1 1/4 cups flour
1 cup milk
2 tbsp sugar
2 tbsp oil
2 tsp baking powder
1/2 tsp salt
PREP: 5 min COOK: 10 min MAKES NINE 4-INCH PANCAKES
1. In medium bowl, whisk together egg, flour, milk, sugar, oil, baking powder, and salt until smooth.
2. Heat griddle over medium heat and lightly grease; pour batter to form pancakes.
3. For each pancake, cook until bubbles form, flip and cook until golden; serve warm.
*If using self-rising flour, omit baking powder and salt.`;

const PANCAKE_VISION = `Pancakes
1 large egg
1 1/4 cups flour
1 cup milk
2 tbsp sugar
2 tbsp oil
2 tsp baking powder
1/2 tsp salt
PREP: 5 min COOK: 10 min ■ NINE 4-INCH PANCAKES
1. In medium bowl, whisk together egg,
flour, milk, sugar, oil, baking powder,
and salt until smooth.
2. Heat griddle over medium heat and
lightly grease; pour batter to form
pancakes.
3. For each pancake, cook until bubbles
form, flip and cook until golden; serve
warm with addi-
tional milk if neces-
sary.
*If using self-rising flour, omit baking
powder and salt.`;

function expectPancakeResult(r: ReturnType<typeof parseCaption>, original: string, opts?: { hyphenated: boolean }) {
  expect(r.recipe.title).toBe('Pancakes');
  expect(r.recipe.servings).toBe(4);
  // 7 ingredients, none of them a misclassified numbered step.
  expect(r.recipe.ingredients.map((i) => i.name)).toHaveLength(7);
  for (const bad of ['In medium', 'Heat griddle', 'For each']) {
    expect(r.recipe.ingredients.some((i) => i.name.startsWith(bad))).toBe(false);
  }
  for (const want of ['egg', 'flour', 'milk', 'sugar', 'oil', 'baking powder', 'salt']) {
    expect(r.recipe.ingredients.some((i) => i.name.toLowerCase().includes(want))).toBe(true);
  }
  // "1 large egg" keeps "large" in the name — it is not a unit.
  const egg = r.recipe.ingredients.find((i) => i.name.toLowerCase().includes('egg'));
  expect(egg?.quantity).toBe(1);
  expect(egg?.unit ?? '').toBe('');
  expect(egg?.display).toBe('1 large egg');
  expect(egg?.name).toBe('large egg');
  // 3 joined steps, no hyphen fragments, no PREP header leaking into steps.
  expect(r.recipe.steps.map((s) => s.text)).toHaveLength(3);
  expect(r.recipe.steps[0]!.text).toContain('In medium bowl');
  expect(r.recipe.steps[1]!.text).toContain('Heat griddle');
  expect(r.recipe.steps[2]!.text).toContain('For each pancake');
  for (const s of r.recipe.steps) {
    expect(s.text).not.toContain('PREP');
    expect(s.text.endsWith('-')).toBe(false);
    expect(s.text).not.toMatch(/[a-z]-\s/i);
  }
  if (opts?.hyphenated) {
    // De-hyphenated Vision fragments rejoin with no space.
    expect(r.recipe.steps[2]!.text).toContain('additional');
    expect(r.recipe.steps[2]!.text).toContain('necessary');
  }
  // Footnote is preserved but never becomes a numbered step.
  expect(r.recipe.steps).toHaveLength(3);
  // Original text (incl. PREP line + footnote) stays in the description.
  expect(r.recipe.description).toContain('PREP');
  expect(r.recipe.description).toContain('If using self-rising flour');
  expect(r.recipe.description).toContain(original.split('\n')[1]!);
  // PREP/COOK minutes extracted, servings left at default.
  expect(r.recipe.prepMinutes).toBe(5);
  expect(r.recipe.cookMinutes).toBe(10);
}

describe('pancake cookbook photo OCR', () => {
  it('parses clean pasted lines: 7 ingredients, 3 steps', () => {
    expectPancakeResult(parseCaption(PANCAKE_CLEAN), PANCAKE_CLEAN);
  });
  it('parses hyphenated Vision-style lines: 7 ingredients, 3 steps', () => {
    expectPancakeResult(parseCaption(PANCAKE_VISION), PANCAKE_VISION, { hyphenated: true });
  });
  it('supports unicode and mixed fractions, known units only', () => {
    const r = parseCaption('Fractions\n¾ cup milk\n1½ cups flour\n¼ tsp salt\nStir well.');
    const byName = Object.fromEntries(r.recipe.ingredients.map((i) => [i.name, i]));
    expect(byName['milk']?.quantity).toBeCloseTo(0.75);
    expect(byName['milk']?.unit).toBe('cup');
    expect(byName['flour']?.quantity).toBeCloseTo(1.5);
    expect(byName['flour']?.unit).toBe('cups');
    expect(byName['salt']?.quantity).toBeCloseTo(0.25);
    // Unknown words after a qty are name, not unit ...
    const egg = parseCaption('T\n1 large egg\nCook.');
    expect(egg.recipe.ingredients[0]?.unit ?? '').toBe('');
    expect(egg.recipe.ingredients[0]?.name).toBe('large egg');
    // ... and bare leading numbers (temps, counts) are never ingredients.
    const temp = parseCaption('T\n375°F oven\n2 cups flour\nBake.');
    expect(temp.recipe.ingredients.some((i) => /375|°F/.test(i.name))).toBe(false);
    expect(temp.recipe.ingredients.map((i) => i.name)).toEqual(['flour']);
  });

  it('parses qty with no space before the unit ("2cups flour", "1/2tsp salt")', () => {
    const r = parseCaption('NoSpace\n2cups flour\n1/2tsp salt\nMix well.');
    const byName = Object.fromEntries(r.recipe.ingredients.map((i) => [i.name, i]));
    expect(byName['flour']?.quantity).toBe(2);
    expect(byName['flour']?.unit).toBe('cups');
    expect(byName['salt']?.quantity).toBeCloseTo(0.5);
    expect(byName['salt']?.unit).toBe('tsp');
  });
  it('does not treat ordinary sentences as meta lines', () => {
    const r = parseCaption('T\n2 cups flour\nMake the batter\nServe warm with syrup\nMake sure the pan is hot');
    expect(r.recipe.steps.map((s) => s.text)).toEqual([
      'Make the batter',
      'Serve warm with syrup',
      'Make sure the pan is hot',
    ]);
    // ... but the uppercase PREP/COOK header still parses.
    const h = parseCaption('Pancakes\n2 cups flour\nPREP: 5 min COOK: 10 min ■ NINE 4-INCH PANCAKES\n1. Stir well.');
    expect(h.recipe.prepMinutes).toBe(5);
    expect(h.recipe.cookMinutes).toBe(10);
    expect(h.recipe.steps.map((s) => s.text)).toEqual(['Stir well.']);
  });
  it('clamps minutes: rejects prep/cook over 10080', () => {
    const r = parseCaption('T\nPREP: 20000 min COOK: 30000 min\n2 cups flour\nBake.');
    expect(r.recipe.prepMinutes).toBeUndefined();
    expect(r.recipe.cookMinutes).toBeUndefined();
    expect(r.recipe.ingredients.map((i) => i.name)).toEqual(['flour']);
  });
  it('rejects bare-F and degrees temperatures as ingredients', () => {
    const r = parseCaption('T\n375 F oven\n350 degrees Fahrenheit\n350 degrees F\n2 cups flour\nBake.');
    expect(r.recipe.ingredients.map((i) => i.name)).toEqual(['flour']);
  });
  it('ends footnote mode at a following ingredient line', () => {
    const r = parseCaption('T\n2 cups sugar\n*See note about flour\n2 cups flour\nBake until golden.');
    expect(r.recipe.ingredients.map((i) => i.name)).toContain('sugar');
    expect(r.recipe.ingredients.map((i) => i.name)).toContain('flour');
  });
  it('dehyphenates syllable breaks but keeps compound hyphens', () => {
    const r = parseCaption('Bread\nall-\npurpose flour\n2 cups water\nMix and bake.');
    expect(r.recipe.ingredients[0]?.name).toBe('all-purpose flour');
    const s = parseCaption('Soup\n2 cups broth\nwarm with addi-\ntional milk\nServe hot.');
    expect(s.recipe.steps.map((x) => x.text).join(' ')).toContain('additional');
  });
  it('meta lines: case-insensitive PREP/COOK, digit-gated MAKES/SERVES', () => {
    // "Makes 4 servings" -> meta (skipped, never ingredient/step).
    const makes = parseCaption('T\n2 cups flour\nMakes 4 servings\nBake.');
    expect(makes.recipe.ingredients.map((i) => i.name)).toEqual(['flour']);
    expect(makes.recipe.steps.map((s) => s.text)).toEqual(['Bake.']);
    // "Serves 4" -> meta.
    const serves = parseCaption('T\n2 cups flour\nServes 4\nBake.');
    expect(serves.recipe.ingredients.map((i) => i.name)).toEqual(['flour']);
    expect(serves.recipe.steps.map((s) => s.text)).toEqual(['Bake.']);
    // "Make the batter" -> NOT meta (survives as a step).
    const make = parseCaption('T\n2 cups flour\nMake the batter\nBake.');
    expect(make.recipe.steps.map((s) => s.text)).toContain('Make the batter');
    // "Serve warm with syrup" -> NOT meta.
    const serve = parseCaption('T\n2 cups flour\nServe warm with syrup\nBake.');
    expect(serve.recipe.steps.map((s) => s.text)).toContain('Serve warm with syrup');
    // "Prep: 5 min" -> meta (case-insensitive header, minutes extracted).
    const prep = parseCaption('T\n2 cups flour\nPrep: 5 min\nBake.');
    expect(prep.recipe.prepMinutes).toBe(5);
    expect(prep.recipe.steps.map((s) => s.text)).toEqual(['Bake.']);
    // "PREP: 5 min COOK: 10 min" -> meta.
    const both = parseCaption('T\n2 cups flour\nPREP: 5 min COOK: 10 min\nBake.');
    expect(both.recipe.prepMinutes).toBe(5);
    expect(both.recipe.cookMinutes).toBe(10);
    expect(both.recipe.steps.map((s) => s.text)).toEqual(['Bake.']);
  });
  it('parses hour+minute durations and bare numbers', () => {
    const hr = parseCaption('T\nCOOK: 1 HR 15 MIN\n2 cups flour\nBake.');
    expect(hr.recipe.cookMinutes).toBe(75);
    const min = parseCaption('T\nPREP: 10 MIN\n2 cups flour\nBake.');
    expect(min.recipe.prepMinutes).toBe(10);
    const bare = parseCaption('T\nPREP: 5\n2 cups flour\nBake.');
    expect(bare.recipe.prepMinutes).toBe(5);
  });
  it('dehyphenate keep-list: gluten keeps hyphen, pre rejoins', () => {
    const g = parseCaption('Bread\ngluten-\nfree flour\n2 cups water\nMix and bake.');
    expect(g.recipe.ingredients[0]?.name).toBe('gluten-free flour');
    const p = parseCaption('Soup\n2 cups broth\nwarm with pre-\npare ahead\nServe hot.');
    expect(p.recipe.steps.map((x) => x.text).join(' ')).toContain('prepare');
    expect(p.recipe.steps.map((x) => x.text).join(' ')).not.toContain('pre-pare');
  });
});
