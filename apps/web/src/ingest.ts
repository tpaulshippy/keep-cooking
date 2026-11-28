// Pure helpers for the web Ingest tabs (Link / Text / Photo).
// DOM-free so they are unit-testable; viewIngest in main.ts owns all DOM I/O.
import type { RecipeInput } from './api';

/** First non-empty trimmed line, or '' when the text is blank. */
export function firstNonEmptyLine(text: string): string {
  for (const line of text.split(/\r?\n/)) {
    const t = line.trim();
    if (t) return t;
  }
  return '';
}

/**
 * Offline/local parse of pasted or transcribed text.
 * Same RecipeInput shape as the Link tab offline draft
 * ({ title, description, servings, ingredients, steps, sourceUrl? }),
 * plus source:'clip' mirroring the server caption fallback.
 * Title hint = first non-empty line (max 60 chars, matching Link drafts).
 * Quantity-led lines (e.g. "2 cups flour", "1/2 tsp salt") become
 * ingredients — mirroring api/src/clip.ts parseCaption — so the offline
 * preview shows ingredients instead of dropping them into steps.
 * Field caps mirror recipeInputSchema (description 8000, step text 8000,
 * ingredient name 300 / display 120) so the local draft stays valid.
 */
const UNICODE_FRACTIONS: Record<string, string> = {
  '½': '1/2', '¼': '1/4', '¾': '3/4',
  '⅓': '1/3', '⅔': '2/3',
  '⅛': '1/8', '⅜': '3/8', '⅝': '5/8', '⅞': '7/8',
  '⅙': '1/6', '⅚': '5/6',
  '⅕': '1/5', '⅖': '2/5', '⅗': '3/5', '⅘': '4/5',
  '⅐': '1/7', '⅑': '1/9', '⅒': '1/10',
};

/** Expand unicode fractions to ascii ("¾" -> "3/4", "1½" -> "1 1/2"). */
function expandUnicodeFractions(s: string): string {
  return s.replace(/(\d)?([½¼¾⅓⅔⅛⅜⅝⅞⅙⅚⅕⅖⅗⅘⅐⅑⅒])/g, (m, d: string | undefined, f: string) => {
    const rep = UNICODE_FRACTIONS[f] ?? f;
    return d ? `${d} ${rep}` : rep;
  });
}

/**
 * Only these tokens (case-insensitive, trailing punctuation ignored) count as
 * a unit. Any other word after a qty (e.g. "large" in "1 large egg") is part
 * of the ingredient name — never a unit.
 */
const KNOWN_UNITS = new Set([
  'teaspoon', 'teaspoons', 'tsp',
  'tablespoon', 'tablespoons', 'tbsp', 'tbs',
  'cup', 'cups', 'c',
  'pint', 'pints', 'pt',
  'quart', 'quarts', 'qt',
  'gallon', 'gallons', 'gal',
  'milliliter', 'milliliters', 'millilitre', 'millilitres', 'ml',
  'liter', 'liters', 'litre', 'litres', 'l',
  'gram', 'grams', 'g',
  'kilogram', 'kilograms', 'kg',
  'milligram', 'milligrams', 'mg',
  'ounce', 'ounces', 'oz',
  'pound', 'pounds', 'lb', 'lbs',
  'clove', 'cloves',
  'can', 'cans',
  'pack', 'packs', 'package', 'packages',
  'slice', 'slices',
  'pinch', 'pinches',
  'dash', 'dashes',
  'stick', 'sticks',
  'bunch', 'bunches',
  'sprig', 'sprigs',
  'stalk', 'stalks',
  'head', 'heads',
  'piece', 'pieces',
  'cube', 'cubes',
  'strip', 'strips',
  'scoop', 'scoops',
  'box', 'boxes',
  'bag', 'bags',
  'bottle', 'bottles',
  'jar', 'jars',
  'envelope', 'envelopes',
  'carton', 'cartons',
  'drop', 'drops',
]);

function normUnitToken(tok: string): string {
  return tok.toLowerCase().replace(/[^a-z]/g, '');
}

const QTY_NUM_SRC = '(?:\\d+\\s+\\d+/\\d+|\\d+/\\d+|\\d+(?:\\.\\d+)?)';
const QTY_LINE_RE = new RegExp(`^(${QTY_NUM_SRC})\\s*(.+)$`);
const NUMBERED_LINE_RE = /^\d+[.)]\s+/;
const FOOTNOTE_LINE_RE = /^\*/;
const PASTED_STEP_VERB_RE = /^(add|mix|heat|bake|stir|cook|serve|top|pour|chop|diced|minced)/i;

/** Header/meta lines (PREP/COOK/YIELD...) are never ingredients or steps.
 * PREP/COOK/TOTAL match case-insensitively ("Prep: 5 min" is a header);
 * MAKES/SERVES/SERVINGS/YIELD require a following digit so ordinary
 * sentences ("Make the batter", "Serve warm with syrup") never match.
 * Mirrors api/src/clip.ts. */
function isMetaLine(line: string): boolean {
  if (/^\s*(PREP|COOK|TOTAL(\s+TIME)?)\s*:/i.test(line)) return true;
  if (/\bPREP\s*:/i.test(line) && /\bCOOK\s*:/i.test(line)) return true;
  if (/^\s*(MAKES?|SERVES?|SERVINGS?|YIELD)\b(?=\s*\d)/i.test(line)) return true;
  if (/^\s*[■●▪◾⬛]\s*/.test(line) && /\b(NINE|MAKES?|SERVES?|SERVINGS?|YIELD|PANCAKES?|-INCH)\b/.test(line)) return true;
  return false;
}

function minutesAfter(label: string, line: string): number | null {
  const lm = line.match(new RegExp(`${label}\\s*:?`, 'i'));
  if (!lm || lm.index == null) return null;
  // Scope to this label's segment: cut before the next header label so a
  // combined "PREP: 5 min COOK: 10 min" line yields 5 and 10, not 15 and 15.
  // Mirrors api/src/clip.ts.
  const after = line.slice(lm.index + lm[0].length);
  const cut = after.search(/\b(PREP|COOK|TOTAL(\s+TIME)?|MAKES?|SERVES?|SERVINGS?|YIELD)\b/i);
  const seg = cut >= 0 ? after.slice(0, cut) : after;
  let hours = 0;
  let mins = 0;
  let sawUnit = false;
  for (const m of seg.matchAll(/(\d+)\s*(hours?|hrs?)\b/gi)) {
    sawUnit = true;
    hours += Number(m[1]) * 60;
  }
  for (const m of seg.matchAll(/(\d+)\s*(minutes?|mins?)\b/gi)) {
    sawUnit = true;
    mins += Number(m[1]);
  }
  if (sawUnit) {
    const total = hours + mins;
    if (!Number.isFinite(total) || total < 0 || total > 10080) return null;
    return total;
  }
  const m = after.match(/^\s*(\d+)/);
  if (!m) return null;
  const n = Number(m[1]);
  if (!Number.isFinite(n) || n < 0 || n > 10080) return null;
  return n;
}

function parseQtyValue(raw: string): number | null {
  const parts = raw.trim().split(/\s+/);
  let total = 0;
  for (const p of parts) {
    if (p.includes('/')) {
      const [a, b] = p.split('/').map(Number);
      if (!b) return null;
      total += a! / b!;
    } else {
      const n = Number(p);
      if (!Number.isFinite(n)) return null;
      total += n;
    }
  }
  return total;
}

interface QtyIngredient {
  name: string;
  quantity: number;
  unit: string;
}

/**
 * Parse a qty-led ingredient line, or null when the line is not an
 * ingredient. A leading number only counts when followed by a known unit
 * ("2 tbsp sugar") or a short unit-less noun phrase ("1 large egg",
 * "2 eggs") — so numbered steps ("1. In medium bowl...") and temperatures
 * ("375°F...") never become ingredients.
 */
function parseQtyIngredientLine(line: string): QtyIngredient | null {
  const expanded = expandUnicodeFractions(line).trim();
  if (/[°]/.test(expanded)) return null;
  const qm = expanded.match(QTY_LINE_RE);
  if (!qm) return null;
  const rest = qm[2]!.trim();
  if (!/^[A-Za-z'“"(\[]/.test(rest)) return null;
  if (/^[A-Za-z]\s+\d/.test(rest)) return null; // dimensions ("x 13 inch")
  const qty = parseQtyValue(qm[1]!.trim());
  if (qty == null || !Number.isFinite(qty)) return null;
  const words = rest.split(/\s+/);
  if (KNOWN_UNITS.has(normUnitToken(words[0]!)) && words.length >= 2) {
    const unit = words[0]!.replace(/['"“”‘’).,;:!?()\]]+$/, '');
    return { name: words.slice(1).join(' '), quantity: qty, unit };
  }
  // Temperatures ("375 F oven", "350 degrees Fahrenheit", "350 degrees F")
  // are never ingredients. Mirrors api/src/clip.ts.
  if (/\b\d+\s*[FC]\b/.test(expanded) || /\bdegrees?\b/i.test(expanded)) return null;
  // Unit-less noun phrase only: long sentences are steps, not ingredients.
  if (words.length > 6) return null;
  return { name: rest, quantity: qty, unit: '' };
}

/**
 * Join hyphenated line-break splits from Vision OCR. Only true syllable
 * breaks rejoin with no space ("addi-" + "tional" = "additional"): the next
 * line must start lowercase, and compound-word prefixes ("all-" + "purpose")
 * keep their hyphen. Mirrors api/src/clip.ts.
 */
function dehyphenateLines(lines: string[]): string[] {
  const out: string[] = [];
  let i = 0;
  while (i < lines.length) {
    let cur = lines[i]!;
    while (cur.endsWith('-') && i + 1 < lines.length) {
      const nxt = lines[i + 1]!.trimStart().replace(/^([-•]\s+|\d+[.)]\s+)/, '');
      if (!/^[a-z]/.test(nxt)) break;
      const frag = cur.slice(0, -1).match(/([A-Za-z]+)$/)?.[1] ?? '';
      const keepHyphen = /^(all|self|whole|well|semi|non|gluten|sugar|dairy|low|high|fat)$/i.test(frag);
      cur = keepHyphen ? cur + nxt : cur.slice(0, -1) + nxt;
      i++;
    }
    out.push(cur);
    i++;
  }
  return out;
}

function parsePastedQtyIngredient(
  line: string,
  position: number,
): { name: string; quantity?: number | null; unit?: string; display?: string; position?: number } | null {
  const qi = parseQtyIngredientLine(line);
  if (!qi) return null;
  return {
    name: qi.name.slice(0, 300),
    quantity: qi.quantity,
    unit: qi.unit.slice(0, 60),
    display: line.slice(0, 120),
    position,
  };
}

export function parsePastedText(
  caption: string,
  opts?: { sourceUrl?: string },
): RecipeInput {
  const rawLines = caption
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);
  const lines = dehyphenateLines(rawLines);
  const title = (lines[0] ?? '').replace(/^([-*•]\s+|\d+[.)]\s+)/, '').trim().slice(0, 60) || 'Pasted draft';
  const ingredients: { name: string; quantity?: number | null; unit?: string; display?: string; position?: number }[] = [];
  const steps: { text: string; position: number }[] = [];
  let prepMinutes: number | null = null;
  let cookMinutes: number | null = null;
  let sawNumbered = false;
  let inFootnote = false;
  if (lines.length === 1) {
    // Single-line paste: keep the line as one step (nothing else to split).
    steps.push({ text: lines[0]!.slice(0, 8000), position: 0 });
  } else {
    for (const raw of lines.slice(1)) {
      const line = raw.trim();
      if (!line) continue;
      if (isMetaLine(line)) {
        prepMinutes ??= minutesAfter('PREP', line);
        cookMinutes ??= minutesAfter('COOK', line);
        continue;
      }
      if (FOOTNOTE_LINE_RE.test(line)) {
        inFootnote = true;
        continue;
      }
      const numMark = line.match(NUMBERED_LINE_RE);
      if (numMark) {
        inFootnote = false;
        sawNumbered = true;
        const text = line.slice(numMark[0].length).trim().slice(0, 8000);
        if (text && steps.length < 200) steps.push({ text, position: steps.length });
        continue;
      }
      if (inFootnote) {
        // Footnote mode ends when the line looks like a fresh line (mirrors
        // api/src/clip.ts): a qty+known-unit ingredient or a capital-start
        // sentence ending with a period (length > 40). Otherwise only
        // lowercase-start continuations and short fragments stay swallowed.
        const deb = line.replace(/^([-•]\s+)/, '').trim();
        const qiFoot = parseQtyIngredientLine(deb);
        const isFreshSentence = /^[A-Z].*\.\s*$/.test(line) && line.length > 40;
        const isContinuation = /^[a-z]/.test(line) || line.length < 40;
        if ((qiFoot && qiFoot.unit) || isFreshSentence || !isContinuation) {
          inFootnote = false;
        } else {
          // Wrapped footnote continuation — stays in the description, never
          // a step or ingredient.
          continue;
        }
      }
      if (/^[\d\s.,;:•\-–—_]+$/.test(line)) continue; // OCR noise (page numbers)
      if (sawNumbered) {
        // Soft-wrapped OCR continuation of the current numbered step.
        steps[steps.length - 1]!.text = `${steps[steps.length - 1]!.text} ${line}`.slice(0, 8000);
        continue;
      }
      const debulleted = line.replace(/^([-•]\s+)/, '').trim();
      const ing = parsePastedQtyIngredient(debulleted, ingredients.length);
      if (ing) {
        if (ingredients.length < 200) ingredients.push(ing);
        continue;
      }
      if (line.length < 140 && PASTED_STEP_VERB_RE.test(debulleted)) {
        if (steps.length < 200) steps.push({ text: debulleted.slice(0, 8000), position: steps.length });
        continue;
      }
      if (ingredients.length === 0 && !/^\d/.test(debulleted)) {
        ingredients.push({ name: debulleted.slice(0, 300), display: debulleted.slice(0, 120), position: 0 });
        continue;
      }
      if (steps.length < 200) steps.push({ text: debulleted.slice(0, 8000), position: steps.length });
    }
  }
  return {
    title,
    description: caption.trim().slice(0, 8000),
    servings: 4,
    source: 'clip',
    ingredients,
    steps,
    ...(prepMinutes != null ? { prepMinutes } : {}),
    ...(cookMinutes != null ? { cookMinutes } : {}),
    ...(opts?.sourceUrl ? { sourceUrl: opts.sourceUrl } : {}),
  };
}

/** Flatten a clipped/parsed recipe into editable preview field text. */
export function recipeToPreviewFields(recipe: RecipeInput): {
  title: string;
  ingredientsText: string;
  stepsText: string;
} {
  const ings = Array.isArray(recipe.ingredients) ? recipe.ingredients : [];
  const steps = Array.isArray(recipe.steps) ? recipe.steps : [];
  return {
    title: recipe.title ?? '',
    ingredientsText: ings
      .map((i) => (i.display ?? i.name ?? '').trim())
      .filter(Boolean)
      .join('\n'),
    stepsText: steps
      .map((s) => (s.text ?? '').trim())
      .filter(Boolean)
      .join('\n'),
  };
}

/**
 * Rebuild a RecipeInput from the editable preview fields.
 * Preserves the base (ClipReport.recipe / offline draft) metadata — source,
 * sourceUrl, servings, description, categories, etc. — overlaying only the
 * edited title/ingredients/steps. Keeps the Link-tab offline draft shape when
 * no base is given.
 */
export function previewToRecipeInput(
  fields: { title: string; ingredientsText: string; stepsText: string },
  baseOrExtra?: RecipeInput | { description?: string; sourceUrl?: string },
  maybeExtra?: { description?: string; sourceUrl?: string },
): RecipeInput {
  const isBaseRecipe = (
    v: unknown,
  ): v is RecipeInput =>
    typeof v === 'object' &&
    v !== null &&
    ('title' in v ||
      'servings' in v ||
      'ingredients' in v ||
      'steps' in v ||
      'source' in v ||
      'categories' in v);
  const base: RecipeInput = isBaseRecipe(baseOrExtra)
    ? (baseOrExtra as RecipeInput)
    : ({} as RecipeInput);
  const legacyExtra = isBaseRecipe(baseOrExtra)
    ? {}
    : ((baseOrExtra ?? {}) as { description?: string; sourceUrl?: string });
  const extra = { ...legacyExtra, ...(maybeExtra ?? {}) };
  const title = fields.title.trim().slice(0, 60) || 'Pasted draft';
  const ingredients = fields.ingredientsText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean)
    .map((line, position) => ({ name: line, display: line, position }));
  const steps = fields.stepsText
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean)
    .map((text, position) => ({ text, position }));
  const baseDescription =
    typeof base.description === 'string' ? base.description : undefined;
  const description = extra.description ?? baseDescription ?? fields.stepsText.trim();
  const servings = base.servings ?? 4;
  const baseSourceUrl =
    typeof base.sourceUrl === 'string' ? base.sourceUrl : undefined;
  const sourceUrl = extra.sourceUrl ?? baseSourceUrl;
  return {
    ...base,
    title,
    description,
    servings,
    ingredients,
    steps,
    ...(sourceUrl ? { sourceUrl } : {}),
  };
}
