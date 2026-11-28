import { describe, expect, it } from 'vitest';
import {
  firstNonEmptyLine,
  parsePastedText,
  previewToRecipeInput,
  recipeToPreviewFields,
} from './ingest';

describe('firstNonEmptyLine', () => {
  it('returns the first non-empty line', () => {
    expect(firstNonEmptyLine('\n  \nPancakes\n2 eggs')).toBe('Pancakes');
  });
  it('returns empty for blank text', () => {
    expect(firstNonEmptyLine('  \n ')).toBe('');
  });
});

describe('parsePastedText', () => {
  it('uses the first line as the title hint', () => {
    const r = parsePastedText('Pancakes\n2 eggs\nMix and cook');
    expect(r.title).toBe('Pancakes');
    expect(r.servings).toBe(4);
    expect(r.ingredients?.map((i) => i.display ?? i.name)).toEqual(['2 eggs']);
    expect(r.steps?.map((s) => s.text)).toEqual(['Mix and cook']);
    expect(r.description).toBe('Pancakes\n2 eggs\nMix and cook');
  });
  it('splits quantity-led lines into ingredients like the server caption fallback', () => {
    const r = parsePastedText('Pancakes\n2 cups flour\n1/2 tsp salt\nMix and cook');
    expect(r.ingredients?.map((i) => i.display ?? i.name)).toEqual([
      '2 cups flour',
      '1/2 tsp salt',
    ]);
    expect(r.ingredients?.[0]).toMatchObject({ quantity: 2, unit: 'cups' });
    expect(r.ingredients?.[1]?.quantity).toBeCloseTo(0.5);
    expect(r.steps?.map((s) => s.text)).toEqual(['Mix and cook']);
  });
  it('tags the offline draft with source clip', () => {
    expect(parsePastedText('Soup\n2 cups water\nBoil').source).toBe('clip');
  });
  it('caps description and step text to the recipe limits', () => {
    const long = 'x'.repeat(9000);
    const r = parsePastedText(`Title\n${long}`);
    expect((r.description ?? '').length).toBeLessThanOrEqual(8000);
    for (const s of r.steps ?? []) expect(s.text.length).toBeLessThanOrEqual(8000);
    // Single-line overflow still truncates rather than dropping.
    const single = parsePastedText(long);
    expect((single.description ?? '').length).toBeLessThanOrEqual(8000);
  });
  it('falls back to a draft title for blank text', () => {
    const r = parsePastedText('   ');
    expect(r.title).toBe('Pasted draft');
    expect(r.steps).toEqual([]);
  });
  it('keeps the Link-tab offline draft shape (plus source clip)', () => {
    const r = parsePastedText('Soup\nBoil water');
    expect(Object.keys(r).sort()).toEqual(
      ['description', 'ingredients', 'servings', 'source', 'steps', 'title'].sort(),
    );
  });
  it('carries sourceUrl through when given', () => {
    const r = parsePastedText('Soup\nBoil', { sourceUrl: 'https://x.example' });
    expect(r.sourceUrl).toBe('https://x.example');
  });
});

describe('pancake cookbook photo OCR', () => {
  const CLEAN = `Pancakes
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
  const VISION = `Pancakes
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
  for (const [label, text] of [['clean', CLEAN], ['vision', VISION]] as const) {
    it(`parses ${label} lines: 7 ingredients, 3 steps`, () => {
      const r = parsePastedText(text);
      expect(r.title).toBe('Pancakes');
      expect(r.ingredients?.map((i) => i.name)).toHaveLength(7);
      for (const bad of ['In medium', 'Heat griddle', 'For each']) {
        expect(r.ingredients?.some((i) => i.name.startsWith(bad))).toBe(false);
      }
      const egg = r.ingredients?.find((i) => i.name.toLowerCase().includes('egg'));
      expect(egg?.quantity).toBe(1);
      expect(egg?.unit ?? '').toBe('');
      expect(egg?.name).toBe('large egg');
      expect(r.steps?.map((s) => s.text)).toHaveLength(3);
      expect(r.steps?.[0]?.text).toContain('In medium bowl');
      expect(r.steps?.[1]?.text).toContain('Heat griddle');
      expect(r.steps?.[2]?.text).toContain('For each pancake');
      for (const s of r.steps ?? []) {
        expect(s.text).not.toContain('PREP');
        expect(s.text.endsWith('-')).toBe(false);
      }
      expect(r.description).toContain('PREP');
      expect(r.description).toContain('If using self-rising flour');
    });
  }
  it('supports unicode fractions without misclassifying steps', () => {
    const r = parsePastedText('Fractions\n¾ cup milk\n1½ cups flour\nStir well.');
    expect(r.ingredients?.find((i) => i.name === 'milk')?.quantity).toBeCloseTo(0.75);
    expect(r.ingredients?.find((i) => i.name === 'flour')?.quantity).toBeCloseTo(1.5);
  });
});

describe('preview round-trip', () => {
  it('flattens and rebuilds title/ingredients/steps while preserving base metadata', () => {
    const base = {
      title: 'Omelet',
      description: 'orig',
      servings: 2,
      source: 'grandma',
      sourceUrl: 'https://example.com/omelet',
      categories: ['breakfast'],
      ingredients: [{ name: '2 eggs', display: '2 eggs', position: 0 }],
      steps: [{ text: 'Beat eggs', position: 0 }],
    };
    const fields = recipeToPreviewFields(base);
    expect(fields).toEqual({
      title: 'Omelet',
      ingredientsText: '2 eggs',
      stepsText: 'Beat eggs',
    });
    const rebuilt = previewToRecipeInput(
      {
        title: ` ${fields.title} `,
        ingredientsText: `${fields.ingredientsText}\n`,
        stepsText: `${fields.stepsText}\nServe`,
      },
      base,
      { description: 'orig' },
    );
    expect(rebuilt.title).toBe('Omelet');
    expect(rebuilt.ingredients?.map((i) => i.name)).toEqual(['2 eggs']);
    expect(rebuilt.steps?.map((s) => s.text)).toEqual(['Beat eggs', 'Serve']);
    expect(rebuilt.description).toBe('orig');
    expect(rebuilt.servings).toBe(2);
    expect(rebuilt.source).toBe('grandma');
    expect(rebuilt.sourceUrl).toBe('https://example.com/omelet');
    expect(rebuilt.categories).toEqual(['breakfast']);
  });
});
