import { describe, expect, it } from 'vitest';
import { combineGroceries, resolveCheckedState, type PlannedIngredient } from './grocery.js';

const dept = (k: string) =>
  ({
    'olive oil': 'Pantry Staples',
    'black pepper': 'Pantry Staples',
    'chicken breast': 'Meat & Seafood',
    'red wine vinegar': 'Pantry Staples',
    'diced tomatoes': 'Pantry & Dry Goods',
    shallot: 'Produce',
  })[k] ?? 'Other';

describe('combineGroceries', () => {
  it('scales from 4-serving base and combines compatible volume units', () => {
    const items: PlannedIngredient[] = [
      {
        ingredientName: 'red wine vinegar',
        quantity: 2,
        unit: 'tbsp',
        packageSize: null,
        staple: false,
        servings: 2, // 1 tbsp
        baseServings: 4,
      },
      {
        ingredientName: 'red wine vinegar',
        quantity: 3,
        unit: 'tsp',
        packageSize: null,
        staple: false,
        servings: 4, // 3 tsp = 1 tbsp
        baseServings: 4,
      },
    ];

    const out = combineGroceries(items, dept);
    expect(out).toHaveLength(1);
    expect(out[0]).toMatchObject({
      ingredientName: 'red wine vinegar',
      displayAmount: '2 tbsp',
      quantity: 2,
      unit: 'tbsp',
      isStaple: false,
    });
  });

  it('combines compatible weight units (oz + lb) into lb', () => {
    const items: PlannedIngredient[] = [
      {
        ingredientName: 'chicken breast',
        quantity: 12,
        unit: 'oz',
        packageSize: null,
        staple: false,
        servings: 4,
        baseServings: 4,
      },
      {
        ingredientName: 'chicken breast',
        quantity: 1,
        unit: 'lb',
        packageSize: null,
        staple: false,
        servings: 2, // 0.5 lb = 8 oz
        baseServings: 4,
      },
    ];

    const out = combineGroceries(items, dept);
    expect(out[0]).toMatchObject({
      displayAmount: '1 ¼ lb',
      quantity: 1.25,
      unit: 'lb',
    });
  });

  it('rounds container units up to whole buyable packages', () => {
    const items: PlannedIngredient[] = [
      {
        ingredientName: 'diced tomatoes',
        quantity: 1,
        unit: 'can',
        packageSize: '14.5 oz',
        staple: false,
        servings: 2, // 0.5 can -> must round up to 1 can
        baseServings: 4,
      },
    ];

    const out = combineGroceries(items, dept);
    expect(out[0]).toMatchObject({
      displayAmount: '1 (14.5 oz) can',
      quantity: 1,
      unit: 'can',
    });
  });

  it('shows incompatible units together on one line', () => {
    const items: PlannedIngredient[] = [
      {
        ingredientName: 'diced tomatoes',
        quantity: 1,
        unit: 'can',
        packageSize: '14.5 oz',
        staple: false,
        servings: 4,
        baseServings: 4,
      },
      {
        ingredientName: 'diced tomatoes',
        quantity: 1,
        unit: 'cup',
        packageSize: null,
        staple: false,
        servings: 4,
        baseServings: 4,
      },
    ];

    const out = combineGroceries(items, dept);
    expect(out[0]?.displayAmount).toBe('1 (14.5 oz) can + 1 cup');
  });

  it('lists staples without an amount', () => {
    const items: PlannedIngredient[] = [
      {
        ingredientName: 'black pepper',
        quantity: null,
        unit: null,
        packageSize: null,
        staple: true,
        servings: 4,
        baseServings: 4,
      },
    ];

    const out = combineGroceries(items, dept);
    expect(out[0]).toMatchObject({
      ingredientName: 'black pepper',
      displayAmount: null,
      quantity: null,
      isStaple: true,
      department: 'Pantry Staples',
    });
  });
});

describe('resolveCheckedState', () => {
  it('keeps checkmark when quantity stays the same or decreases', () => {
    const prev = { itemKey: 'ing:chicken', checked: true, checkedQuantity: 2, isCustom: false };
    expect(resolveCheckedState(prev, 2)).toEqual({ checked: true, checkedQuantity: 2 });
    expect(resolveCheckedState(prev, 1.5)).toEqual({ checked: true, checkedQuantity: 2 });
  });

  it('unchecks item when quantity increases', () => {
    const prev = { itemKey: 'ing:chicken', checked: true, checkedQuantity: 1, isCustom: false };
    expect(resolveCheckedState(prev, 2)).toEqual({ checked: false, checkedQuantity: null });
  });
});
