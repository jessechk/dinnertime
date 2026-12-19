/**
 * Grocery list combining logic (PLAN.md Section 4):
 * 1. Scale every recipe from its 4-serving US base.
 * 2. Combine the same ingredient when units are compatible; otherwise show both amounts on one line.
 * 3. Round up to something you can buy (whole cans/jars/pkgs/etc., clean fractions for loose units).
 * 4. List staples (salt, oil, spices) without an amount.
 * 5. Preserve custom items and checkmarks on plan edits; uncheck only if you now need more.
 */

export interface PlannedIngredient {
  ingredientName: string;
  quantity: number | null;
  unit: string | null;
  packageSize: string | null;
  staple: boolean;
  servings: number;
  baseServings: number;
}

export interface CombinedGroceryItem {
  itemKey: string;
  ingredientName: string;
  department: string;
  displayAmount: string | null;
  /** Numeric quantity in canonical unit (or null for staples / mixed incompatible units). */
  quantity: number | null;
  unit: string | null;
  isStaple: boolean;
}

export interface ExistingGroceryState {
  itemKey: string;
  checked: boolean;
  checkedQuantity: number | null;
  isCustom: boolean;
}

// Volume units normalized to teaspoons
const VOLUME_TO_TSP: Record<string, number> = {
  tsp: 1,
  teaspoon: 1,
  teaspoons: 1,
  tbsp: 3,
  tablespoon: 3,
  tablespoons: 3,
  'fl oz': 6,
  cup: 48,
  cups: 48,
  pint: 96,
  pints: 96,
  quart: 192,
  quarts: 192,
};

// Weight units normalized to ounces
const WEIGHT_TO_OZ: Record<string, number> = {
  oz: 1,
  ounce: 1,
  ounces: 1,
  lb: 16,
  lbs: 16,
  pound: 16,
  pounds: 16,
};

// Buyable container units that always round UP to whole numbers
const WHOLE_CONTAINER_UNITS = new Set([
  'can',
  'jar',
  'pkg',
  'bag',
  'bottle',
  'box',
  'container',
  'loaf',
  'head',
  'bunch',
  'block',
]);

const UNIT_SINGULAR: Record<string, string> = {
  cans: 'can',
  jars: 'jar',
  pkgs: 'pkg',
  packages: 'pkg',
  package: 'pkg',
  bags: 'bag',
  bottles: 'bottle',
  boxes: 'box',
  containers: 'container',
  loaves: 'loaf',
  heads: 'head',
  bunches: 'bunch',
  blocks: 'block',
  cloves: 'clove',
  slices: 'slice',
  sticks: 'stick',
  sprigs: 'sprig',
  stalks: 'stalk',
  pieces: 'piece',
  fillets: 'fillet',
  links: 'link',
  cups: 'cup',
  pints: 'pint',
  quarts: 'quart',
  lbs: 'lb',
  pounds: 'lb',
  pound: 'lb',
  ounces: 'oz',
  ounce: 'oz',
  teaspoons: 'tsp',
  teaspoon: 'tsp',
  tablespoons: 'tbsp',
  tablespoon: 'tbsp',
};

const UNIT_PLURAL: Record<string, string> = {
  can: 'cans',
  jar: 'jars',
  pkg: 'pkgs',
  bag: 'bags',
  bottle: 'bottles',
  box: 'boxes',
  container: 'containers',
  loaf: 'loaves',
  head: 'heads',
  bunch: 'bunches',
  block: 'blocks',
  clove: 'cloves',
  slice: 'slices',
  stick: 'sticks',
  sprig: 'sprigs',
  stalk: 'stalks',
  piece: 'pieces',
  fillet: 'fillets',
  link: 'links',
  cup: 'cups',
  pint: 'pints',
  quart: 'quarts',
};

export function normalizeIngredientKey(name: string): string {
  return name.trim().toLowerCase().replace(/\s+/g, ' ');
}

export function normalizeUnit(unit: string | null): string | null {
  if (!unit) return null;
  const cleaned = unit.trim().toLowerCase();
  if (!cleaned) return null;
  return UNIT_SINGULAR[cleaned] ?? cleaned;
}

const FRACTIONS: Array<[number, string]> = [
  [0.125, '⅛'],
  [0.25, '¼'],
  [1 / 3, '⅓'],
  [0.375, '⅜'],
  [0.5, '½'],
  [0.625, '⅝'],
  [2 / 3, '⅔'],
  [0.75, '¾'],
  [0.875, '⅞'],
];

export function formatQuantity(value: number): string {
  if (value <= 0) return '0';
  const whole = Math.floor(value);
  const rem = value - whole;

  if (rem < 0.06) {
    return String(Math.max(1, whole));
  }
  if (rem > 0.94) {
    return String(whole + 1);
  }

  let bestFrac = '';
  let bestDiff = Infinity;
  for (const [f, glyph] of FRACTIONS) {
    const diff = Math.abs(rem - f);
    if (diff < bestDiff) {
      bestDiff = diff;
      bestFrac = glyph;
    }
  }
  return whole > 0 ? `${whole} ${bestFrac}` : bestFrac;
}

function formatUnit(unit: string | null, qty: number): string {
  if (!unit) return '';
  if (qty > 1 && UNIT_PLURAL[unit]) return UNIT_PLURAL[unit]!;
  return unit;
}

interface BucketAmount {
  kind: 'volume' | 'weight' | 'count' | 'other';
  /** In tsp for volume, oz for weight, raw number for count/other */
  value: number;
  unit: string | null;
  packageSize: string | null;
}

function formatBucket(b: BucketAmount): { display: string; qty: number; unit: string | null } {
  if (b.kind === 'volume') {
    if (b.value >= 48) {
      const cups = Math.ceil((b.value / 48) * 4) / 4; // round up to nearest 1/4 cup
      return { display: `${formatQuantity(cups)} ${formatUnit('cup', cups)}`, qty: cups, unit: 'cup' };
    }
    if (b.value >= 3) {
      const tbsp = Math.ceil((b.value / 3) * 2) / 2; // round up to nearest 1/2 tbsp
      return { display: `${formatQuantity(tbsp)} tbsp`, qty: tbsp, unit: 'tbsp' };
    }
    const tsp = Math.ceil(b.value * 4) / 4;
    return { display: `${formatQuantity(tsp)} tsp`, qty: tsp, unit: 'tsp' };
  }

  if (b.kind === 'weight') {
    if (b.value >= 16) {
      const lb = Math.ceil((b.value / 16) * 4) / 4; // round up to nearest 1/4 lb
      return { display: `${formatQuantity(lb)} lb`, qty: lb, unit: 'lb' };
    }
    const oz = Math.ceil(b.value * 2) / 2;
    return { display: `${formatQuantity(oz)} oz`, qty: oz, unit: 'oz' };
  }

  const unit = b.unit;
  const rounded = unit && WHOLE_CONTAINER_UNITS.has(unit)
    ? Math.ceil(b.value)
    : unit === null
      ? Math.ceil(b.value * 2) / 2
      : Math.ceil(b.value * 4) / 4;

  const pkgPrefix = b.packageSize ? `(${b.packageSize}) ` : '';
  const unitText = formatUnit(unit, rounded);
  const display = unitText
    ? `${formatQuantity(rounded)} ${pkgPrefix}${unitText}`.trim()
    : formatQuantity(rounded);

  return { display, qty: rounded, unit };
}

export function combineGroceries(
  items: PlannedIngredient[],
  departmentFor: (ingredientKey: string) => string
): CombinedGroceryItem[] {
  const byIngredient = new Map<
    string,
    {
      displayName: string;
      stapleOnly: boolean;
      buckets: Map<string, BucketAmount>;
    }
  >();

  for (const item of items) {
    const key = normalizeIngredientKey(item.ingredientName);
    if (!key) continue;

    let entry = byIngredient.get(key);
    if (!entry) {
      entry = { displayName: item.ingredientName.trim(), stapleOnly: true, buckets: new Map() };
      byIngredient.set(key, entry);
    }

    if (item.staple || item.quantity === null) {
      continue;
    }

    entry.stapleOnly = false;
    const scale = item.baseServings > 0 ? item.servings / item.baseServings : 1;
    const scaledQty = item.quantity * scale;
    const unit = normalizeUnit(item.unit);

    let bucketKey: string;
    let kind: BucketAmount['kind'];
    let value: number;

    if (unit && VOLUME_TO_TSP[unit] !== undefined && !item.packageSize) {
      bucketKey = 'volume';
      kind = 'volume';
      value = scaledQty * VOLUME_TO_TSP[unit]!;
    } else if (unit && WEIGHT_TO_OZ[unit] !== undefined && !item.packageSize) {
      bucketKey = 'weight';
      kind = 'weight';
      value = scaledQty * WEIGHT_TO_OZ[unit]!;
    } else if (unit === null) {
      bucketKey = 'count';
      kind = 'count';
      value = scaledQty;
    } else {
      bucketKey = `other:${unit}:${item.packageSize ?? ''}`;
      kind = 'other';
      value = scaledQty;
    }

    const existing = entry.buckets.get(bucketKey);
    if (existing) {
      existing.value += value;
    } else {
      entry.buckets.set(bucketKey, {
        kind,
        value,
        unit,
        packageSize: item.packageSize,
      });
    }
  }

  const results: CombinedGroceryItem[] = [];

  for (const [key, entry] of byIngredient.entries()) {
    const department = departmentFor(key) || 'Other';

    if (entry.stapleOnly || entry.buckets.size === 0) {
      results.push({
        itemKey: `ing:${key}`,
        ingredientName: entry.displayName,
        department,
        displayAmount: null,
        quantity: null,
        unit: null,
        isStaple: true,
      });
      continue;
    }

    const formatted = Array.from(entry.buckets.values()).map(formatBucket);
    const single = formatted.length === 1 ? formatted[0]! : null;

    results.push({
      itemKey: `ing:${key}`,
      ingredientName: entry.displayName,
      department,
      displayAmount: formatted.map((f) => f.display).join(' + '),
      quantity: single ? single.qty : null,
      unit: single ? single.unit : null,
      isStaple: false,
    });
  }

  return results.sort((a, b) => {
    const deptCmp = a.department.localeCompare(b.department);
    if (deptCmp !== 0) return deptCmp;
    return a.ingredientName.localeCompare(b.ingredientName);
  });
}

/**
 * Determine whether an existing grocery item stays checked after the meal plan changes.
 * Rule 5: Keep checkmarks, and uncheck an item ONLY if you now need more of it.
 */
export function resolveCheckedState(
  prev: ExistingGroceryState | undefined,
  nextQuantity: number | null
): { checked: boolean; checkedQuantity: number | null } {
  if (!prev || !prev.checked) {
    return { checked: false, checkedQuantity: null };
  }
  if (
    prev.checkedQuantity !== null &&
    nextQuantity !== null &&
    nextQuantity > prev.checkedQuantity + 1e-6
  ) {
    return { checked: false, checkedQuantity: null };
  }
  return { checked: true, checkedQuantity: prev.checkedQuantity };
}
