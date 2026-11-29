// Canonical grocery aisles + name → aisle guess (server-side).
// Unifies apps/web/src/aggregate.ts AISLE_RULES with the 15-aisle mobile
// lists (apps/ios/Features/Shop/ShopHelpers.swift,
// apps/android/.../shop/ShopHelpers.kt). Stored values use Title Case;
// matching is case-insensitive. Unknown → 'Other'.

export const canonicalAisles = [
  'Produce',
  'Bakery',
  'Deli',
  'Meat',
  'Seafood',
  'Dairy',
  'Frozen',
  'Canned',
  'Dry Goods',
  'Pasta',
  'Baking',
  'Spices',
  'Snacks',
  'Beverages',
  'Household',
  'Other',
] as const;

export type CanonicalAisle = (typeof canonicalAisles)[number];

const AISLE_RULES: [RegExp, string][] = [
  // Snacks first: chocolate/chips/cookies/candy must win over baking/dry-goods.
  [/chocolate|chips?|crackers?|cookies?|candy|candies|snack|popcorn|pretzel|granola\s*bar|trail\s*mix|peanut|almond|walnut|cashew|\bnuts?\b|nachos?/i, 'Snacks'],
  [/frozen|ice\s*cream|frosting|\bpeas\b/i, 'Frozen'],
  [/seafood|shrimp|salmon|tuna|\bcod\b|tilapia|shellfish|oyster|clam|mussel|crab|lobster/i, 'Seafood'],
  [/milk|cheese|yogurt|yoghurt|butter|cream|\beggs?\b/i, 'Dairy'],
  [/apple|banana|onion|garlic|tomato|lettuce|spinach|potato|carrot|lemon|lime|herb|parsley|cilantro|basil|eggplant|avocado|orange|berry|berries|fruit|vegetable|kale|cucumber|broccoli|mushroom/i, 'Produce'],
  [/chicken|beef|pork|turkey|bacon|sausage|steak|\bham\b|meat/i, 'Meat'],
  [/\bfish\b|anchov|surimi/i, 'Seafood'],
  [/bread|tortilla|\bbun\b|rolls?|bagel|croissant|muffin|cake|donut|doughnut|pastry|pita/i, 'Bakery'],
  [/deli|hummus|charcuterie|salami|prosciutto|pastrami|coleslaw|quiche/i, 'Deli'],
  [/canned|\bcans?\b|soup|broth|\bstock\b/i, 'Canned'],
  [/pasta|spaghetti|noodle|lasagna|macaroni|penne|linguine|ravioli/i, 'Pasta'],
  [/baking(\s*powder|\s*soda)?|yeast|cocoa|vanilla|flour|sugar\b/i, 'Baking'],
  [/spice|salt|pepper|paprika|cumin|oregano|cinnamon|seasoning|turmeric|chili\s*(powder|flakes)?/i, 'Spices'],
  [/coffee|tea|juice|soda|cola|beer|wine|beverage|drink|sparkling|kombucha|lemonade/i, 'Beverages'],
  [/soap|detergent|paper|towel|tissue|cleaner|trash|foil|plastic|napkin|household|bleach/i, 'Household'],
  [/rice|\bbeans?\b|lentil|\boats?\b|quinoa|cereal|grain|oil|vinegar|honey|\bdry\b/i, 'Dry Goods'],
];

export function guessAisle(name: string): string {
  const n = (name ?? '').trim();
  if (!n) return 'Other';
  for (const [re, aisle] of AISLE_RULES) {
    if (re.test(n)) return aisle;
  }
  return 'Other';
}
