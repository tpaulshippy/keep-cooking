// Clip parsers: JSON-LD → reader → caption fallback.
// PII: callers log only { strategy, host, confidence } — never url query
// strings, captions, or parsed content.

export type ClipStrategy = 'jsonld' | 'reader' | 'caption' | 'ocr';

export interface ClipRecipeInput {
  title: string;
  description?: string;
  servings?: number;
  prepMinutes?: number | null;
  cookMinutes?: number | null;
  source?: string;
  sourceUrl?: string;
  categories?: string[];
  ingredients: { name: string; quantity?: number | null; unit?: string; display?: string }[];
  steps: { text: string }[];
}

export interface ClipResult {
  strategy: Exclude<ClipStrategy, 'ocr'>;
  confidence: number;
  warnings: string[];
  sourceUrl?: string;
  recipe: ClipRecipeInput;
}

function text(s: unknown): string {
  return typeof s === 'string' ? s.trim() : '';
}

function asArray<T>(v: T | T[] | undefined): T[] {
  if (v == null) return [];
  return Array.isArray(v) ? v : [v];
}

function stripHtml(html: string): string {
  return html
    .replace(/<script[\s\S]*?<\/script>/gi, ' ')
    .replace(/<style[\s\S]*?<\/style>/gi, ' ')
    .replace(/<[^>]+>/g, ' ')
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;|&apos;/g, "'")
    .replace(/\s+/g, ' ')
    .trim();
}

function firstTag(html: string, tag: string): string {
  const m = html.match(new RegExp(`<${tag}[^>]*>([\\s\\S]*?)<\\/${tag}>`, 'i'));
  return m ? stripHtml(m[1] ?? '') : '';
}

function allListItems(html: string): string[] {
  const out: string[] = [];
  const re = /<li[^>]*>([\s\S]*?)<\/li>/gi;
  let m: RegExpExecArray | null;
  while ((m = re.exec(html)) !== null) {
    const t = stripHtml(m[1] ?? '');
    if (t) out.push(t);
  }
  return out;
}

/** Extract and normalize a schema.org Recipe node from JSON-LD blobs. */
export function parseJsonLd(html: string, sourceUrl?: string): ClipResult | null {
  const scripts: string[] = [];
  const re = /<script[^>]*type=["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi;
  let m: RegExpExecArray | null;
  while ((m = re.exec(html)) !== null) scripts.push(m[1] ?? '');
  for (const raw of scripts) {
    let doc: unknown;
    try {
      doc = JSON.parse(raw);
    } catch {
      continue;
    }
    const nodes: unknown[] = [];
    for (const item of asArray(doc as unknown)) {
      const obj = item as Record<string, unknown>;
      if (obj && typeof obj === 'object' && '@graph' in obj) {
        nodes.push(...asArray(obj['@graph'] as unknown));
      } else nodes.push(item);
    }
    for (const n of nodes) {
      const o = n as Record<string, unknown>;
      if (!o || typeof o !== 'object') continue;
      const t = o['@type'];
      const types = asArray<string>(t as string | string[]);
      if (!types.some((x) => String(x).toLowerCase() === 'recipe')) continue;
      const ingredients = asArray<unknown>(o['recipeIngredient'] as unknown[]).map(text).filter(Boolean);
      const rawSteps = o['recipeInstructions'];
      const steps: { text: string }[] = [];
      for (const s of asArray<unknown>(rawSteps as unknown)) {
        if (typeof s === 'string') {
          if (text(s)) steps.push({ text: text(s) });
        } else if (s && typeof s === 'object') {
          const so = s as Record<string, unknown>;
          const t2 = text(so['text']);
          if (t2) steps.push({ text: t2 });
        }
      }
      const title = text(o['name']);
      if (!title) continue;
      const servings = Number.parseFloat(text((o['recipeYield'] as unknown as string[] | string | undefined) ?? '')) || undefined;
      return {
        strategy: 'jsonld',
        confidence: 0.95,
        warnings: [],
        sourceUrl,
        recipe: {
          title,
          description: text(o['description']) || undefined,
          servings: servings && servings > 0 ? servings : 4,
          source: 'clip',
          sourceUrl,
          ingredients: ingredients.map((name) => ({ name })),
          steps,
        },
      };
    }
  }
  return null;
}

/** Reader fallback: title + list items + paragraphs. */
export function parseReader(html: string, sourceUrl?: string): ClipResult | null {
  const title = firstTag(html, 'h1') || firstTag(html, 'title');
  if (!title) return null;
  const items = allListItems(html);
  const warnings: string[] = [];
  if (items.length === 0) warnings.push('no list items found; ingredients may be incomplete');
  const half = Math.max(1, Math.ceil(items.length / 2));
  return {
    strategy: 'reader',
    confidence: 0.6,
    warnings,
    sourceUrl,
    recipe: {
      title,
      servings: 4,
      source: 'clip',
      sourceUrl,
      ingredients: items.slice(0, half).map((name) => ({ name })),
      steps: items.slice(half).map((t) => ({ text: t })),
    },
  };
}

// --- OCR/caption normalization + classification helpers.
// Mirrored in apps/web/src/ingest.ts (DOM-free offline parse) — keep the two
// in sync when changing qty/unit/step rules.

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

/** Header/meta lines (PREP/COOK/YIELD...) are never ingredients or steps.
 * PREP/COOK/TOTAL match case-insensitively ("Prep: 5 min" is a header);
 * MAKES/SERVES/SERVINGS/YIELD require a following digit so ordinary
 * sentences ("Make the batter", "Serve warm with syrup") never match. */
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
function parseQtyIngredient(line: string): QtyIngredient | null {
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
  // are never ingredients.
  if (/\b\d+\s*[FC]\b/.test(expanded) || /\bdegrees?\b/i.test(expanded)) return null;
  // Unit-less noun phrase only: long sentences are steps, not ingredients.
  if (words.length > 6) return null;
  return { name: rest, quantity: qty, unit: '' };
}

/**
 * Join hyphenated line-break splits from Vision OCR. Only true syllable
 * breaks rejoin with no space ("addi-" + "tional" = "additional"): the next
 * line must start lowercase, and compound-word prefixes ("all-" + "purpose")
 * keep their hyphen.
 */
function dehyphenateLines(lines: string[]): string[] {
  const out: string[] = [];
  let i = 0;
  while (i < lines.length) {
    let cur = lines[i]!;
    while (cur.endsWith('-') && i + 1 < lines.length) {
      const nxt = lines[i + 1]!.trimStart().replace(/^([-\u2022]\s+|\d+[.)]\s+)/, '');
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

/** Caption fallback: first line = title, qty-lines = ingredients, rest = steps. */
export function parseCaption(caption: string, sourceUrl?: string): ClipResult {
  const rawLines = caption
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);
  const warnings: string[] = [];
  if (rawLines.length === 0) {
    return {
      strategy: 'caption',
      confidence: 0.2,
      warnings: ['empty caption'],
      sourceUrl,
      recipe: { title: 'Untitled clip', servings: 4, ingredients: [], steps: [] },
    };
  }
  const lines = dehyphenateLines(rawLines);
  const title = lines[0]!.replace(/^([-*•]\s+|\d+[.)]\s+)/, '').trim() || 'Untitled clip';
  const ingredients: ClipRecipeInput['ingredients'] = [];
  const steps: { text: string }[] = [];
  const footnotes: string[] = [];
  let prepMinutes: number | null = null;
  let cookMinutes: number | null = null;
  let sawNumbered = false;
  let inFootnote = false;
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
      footnotes.push(line.replace(/^\*\s*/, ''));
      continue;
    }
    const numMark = line.match(NUMBERED_LINE_RE);
    if (numMark) {
      inFootnote = false;
      sawNumbered = true;
      const text = line.slice(numMark[0].length).trim();
      if (text) steps.push({ text });
      continue;
    }
    if (inFootnote) {
      // Footnote mode ends when the line looks like a fresh line rather than
      // wrapped continuation: a qty+known-unit ingredient, or a capital-start
      // sentence ending with a period (length > 40). Only lowercase-start
      // continuations and short fragments stay swallowed.
      const deb = line.replace(/^([-\u2022]\s+)/, '').trim();
      const qiFoot = parseQtyIngredient(deb);
      const isFreshSentence = /^[A-Z].*\.\s*$/.test(line) && line.length > 40;
      const isContinuation = /^[a-z]/.test(line) || line.length < 40;
      if ((qiFoot && qiFoot.unit) || isFreshSentence || !isContinuation) {
        inFootnote = false;
      } else {
        // Wrapped footnote continuation — never a step or ingredient.
        footnotes[footnotes.length - 1] += ` ${line}`;
        continue;
      }
    }
    if (/^[\d\s.,;:•\-–—_]+$/.test(line)) continue; // OCR noise (page numbers)
    if (sawNumbered) {
      // Soft-wrapped OCR continuation of the current numbered step.
      steps[steps.length - 1]!.text += ` ${line}`;
      continue;
    }
    const debulleted = line.replace(/^([-\u2022]\s+)/, '').trim();
    const qi = parseQtyIngredient(debulleted);
    if (qi) {
      ingredients.push({
        name: qi.name,
        quantity: qi.quantity,
        unit: qi.unit,
        display: debulleted,
      });
      continue;
    }
    if (line.length < 140 && /^(add|mix|heat|bake|stir|cook|serve|top|pour|chop|diced|minced)/i.test(debulleted)) {
      steps.push({ text: debulleted });
    } else if (ingredients.length === 0 && !/^\d/.test(debulleted)) {
      ingredients.push({ name: debulleted });
    } else {
      steps.push({ text: debulleted });
    }
  }
  if (ingredients.length === 0) warnings.push('no ingredients detected');
  if (steps.length === 0) warnings.push('no steps detected');
  return {
    strategy: 'caption',
    confidence: 0.45,
    warnings,
    sourceUrl,
    recipe: {
      title,
      description: caption.trim().slice(0, 8000) || undefined,
      servings: 4,
      prepMinutes: prepMinutes ?? undefined,
      cookMinutes: cookMinutes ?? undefined,
      source: 'clip',
      sourceUrl,
      ingredients,
      steps,
    },
  };
}

export interface ClipInput {
  url?: string;
  caption?: string;
  source?: string;
  fetchFn?: typeof fetch;
}

function hostOf(url: string): string {
  try {
    return new URL(url).host;
  } catch {
    return 'invalid-url';
  }
}

/**
 * Clip pipeline: JSON-LD → reader → caption. Logs only strategy + host +
 * confidence (no PII). `fetchFn` is injectable for tests.
 * Generic sources `text` (pasted text) and `photo` (photo transcript) use the
 * same caption path: no fetch unless `url` is present; caption parse
 * confidence unchanged. `recipe.source` stays 'clip' for all sources.
 */
export async function clipRecipe(input: ClipInput): Promise<ClipResult & { log: { strategy: string; host?: string; confidence: number } }> {
  const fetchFn = input.fetchFn ?? fetch;
  if (input.url) {
    const host = hostOf(input.url);
    try {
      const ctrl = new AbortController();
      const t = setTimeout(() => ctrl.abort(), 8000);
      let html = '';
      try {
        const res = await fetchFn(input.url, {
          signal: ctrl.signal,
          headers: { 'user-agent': 'KeepCookingClip/0.1 (+https://keepcooking.app)' },
        });
        const ct = res.headers.get('content-type') ?? '';
        if (!res.ok) throw new Error(`http ${res.status}`);
        if (!ct.includes('html') && !ct.includes('json') && !ct.includes('text')) throw new Error(`unsupported content-type ${ct}`);
        html = await res.text();
      } finally {
        clearTimeout(t);
      }
      const jl = parseJsonLd(html, input.url);
      if (jl) {
        console.log(JSON.stringify({ clip: { strategy: 'jsonld', host, confidence: jl.confidence } }));
        return { ...jl, log: { strategy: 'jsonld', host, confidence: jl.confidence } };
      }
      const rd = parseReader(html, input.url);
      if (rd && (rd.recipe.ingredients.length > 0 || rd.recipe.steps.length > 0)) {
        console.log(JSON.stringify({ clip: { strategy: 'reader', host, confidence: rd.confidence } }));
        return { ...rd, log: { strategy: 'reader', host, confidence: rd.confidence } };
      }
      if (input.caption) {
        const cp = parseCaption(input.caption, input.url);
        console.log(JSON.stringify({ clip: { strategy: 'caption', host, confidence: cp.confidence } }));
        return { ...cp, log: { strategy: 'caption', host, confidence: cp.confidence } };
      }
      // No usable reader content and no caption: graceful degradation with
      // warnings (JS/login walls) — never a hallucinated recipe.
      const cp = parseCaption('', input.url);
      console.log(JSON.stringify({ clip: { strategy: 'caption', host, confidence: cp.confidence } }));
      return { ...cp, log: { strategy: 'caption', host, confidence: cp.confidence } };
    } catch {
      if (input.caption) {
        const cp = parseCaption(input.caption, input.url);
        console.log(JSON.stringify({ clip: { strategy: 'caption', host, confidence: cp.confidence, fetchFailed: true } }));
        return { ...cp, log: { strategy: 'caption', host, confidence: cp.confidence } };
      }
      throw Object.assign(new Error('failed to fetch url and no caption provided'), { status: 422 });
    }
  }
  const cp = parseCaption(input.caption ?? '', undefined);
  console.log(JSON.stringify({ clip: { strategy: 'caption', confidence: cp.confidence } }));
  return { ...cp, log: { strategy: 'caption', confidence: cp.confidence } };
}
