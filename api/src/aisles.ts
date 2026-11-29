// Canonical grocery aisles + name → aisle guess (server-side).
// Unifies apps/web/src/aggregate.ts AISLE_RULES with the 15-aisle mobile
// lists (apps/ios/Features/Shop/ShopHelpers.swift,
// apps/android/.../shop/ShopHelpers.kt). Stored values use Title Case;
// matching is case-insensitive. Unknown → 'Other'.

export const canonicalAisles = [
  'Produce',
  'Dairy',
  'Meat',
  'Seafood',
  'Bakery',
  'Deli',
  'Frozen',
  'Dry Goods',
  'Canned Goods',
  'Pasta',
  'Baking',
  'Spices',
  'Snacks',
  'Beverages',
  'Household',
  'Other',
] as const;

export type CanonicalAisle = (typeof canonicalAisles)[number];

// First match wins. Evaluation order is NOT the canonical display order:
// Frozen, Dairy, Snacks, Seafood, Meat, Beverages, Produce, Baking, Bakery,
// Deli, Canned Goods, Pasta, Spices, Dry Goods, Household, Other.
// Baking is evaluated BEFORE Bakery so cake mix / frosting route to Baking,
// not Bakery. Dairy is evaluated BEFORE Snacks so chocolate milk → Dairy.
const AISLE_RULES: [RegExp, string][] = [
  [/frozen|ice\s*cream|frozen\s*pizza|\bpeas\b/i, 'Frozen'],
  [/milk|cheese|yogurt|yoghurt|butter|cream|\beggs?\b|parmesan|mozzarella/i, 'Dairy'],
  [/chocolate|chips?|crackers?|cookies?|candy|candies|snack|popcorn|pretzel|granola\s*bar|trail\s*mix|peanuts?|almonds?|walnuts?|cashews?|\bnuts?\b|nachos?/i, 'Snacks'],
  [/seafood|shrimp|salmon|tuna|\bcod\b|tilapia|shellfish|oyster|clam|mussel|crab|lobster|anchov|surimi|\bfish\b/i, 'Seafood'],
  [/chicken|beef|pork|turkey|bacon|sausage|steak|\bham\b|meat/i, 'Meat'],
  [/coffee|tea|juice|wine|beer|soda|cola|beverage|water|lemonade/i, 'Beverages'],
  // tomato(?!...) keeps "tomato paste" falling through to Canned Goods while
  // every other tomato form stays in Produce.
  [/apple|banana|berries?|avocado|onion|garlic|tomato(?!\s*paste)|lettuce|spinach|potato|carrot|lemon|lime|herb|parsley|cilantro|basil|eggplant|mushroom|cucumber|broccoli|kale|fruit|vegetable|orange|bell\s*pepper|jalape[ñn]o|habanero|sweet\s*pepper|chili\s*pepper|pepperoncini|banana\s*pepper/i, 'Produce'],
  [/flour|sugar\b|baking\b|yeast|vanilla|cocoa|frosting|cake\s*mix|brownie|muffin\s*mix|baking\s*(powder|soda)/i, 'Baking'],
  [/bread|tortilla|\bbun\b|rolls?|bagel|croissant|muffin|donut|doughnut|pastry|pita|\bpizza\b|dough/i, 'Bakery'],
  [/deli|hummus|charcuterie|salami|prosciutto|pastrami|coleslaw|quiche/i, 'Deli'],
  [/canned|\bcans?\b|soup|broth|\bstock\b|tomato\s*paste/i, 'Canned Goods'],
  [/pasta|spaghetti|ramen|noodle|lasagna|macaroni|penne/i, 'Pasta'],
  [/spice|cinnamon|curry|masala|thyme|rosemary|sage|bay\s*leaf|turmeric|cayenne|seasoning|salsa|soy\s*sauce|hot\s*sauce|ketchup|mustard|mayo|mayonnaise|vinegar|\bsalt\b|\bpepper\b|paprika|cumin|oregano/i, 'Spices'],
  [/rice|\boil\b|beans?|lentils?|oats?|cereal|honey|quinoa/i, 'Dry Goods'],
  [/soap|detergent|cleaner|paper\s*towel|toilet|napkin|\bfoil\b|trash\s*bag|sponge|toothpaste|deodorant|lotion|diaper|wipes?|tissue|battery|lightbulb/i, 'Household'],
];

export function guessAisle(name: string): string {
  const n = (name ?? '').trim();
  if (!n) return 'Other';
  for (const [re, aisle] of AISLE_RULES) {
    if (re.test(n)) return aisle;
  }
  return 'Other';
}
