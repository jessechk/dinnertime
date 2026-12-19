export interface Env {
  DB: D1Database;
  PHOTOS: R2Bucket;
  APP_NAME: string;
  BOOTSTRAP_SECRET?: string;
}

export interface AuthContext {
  memberId: string;
  householdId: string;
  email: string;
  displayName: string;
  role: 'owner' | 'member';
  unitSystem: 'US' | 'metric';
}

export interface RecipeIngredientJson {
  name: string;
  quantity: number | null;
  unit: string | null;
  package_size: string | null;
  display: string;
  staple: boolean;
}

export interface GroceryItemRow {
  id: string;
  household_id: string;
  week_start: string;
  item_key: string;
  ingredient_name: string;
  department: string;
  display_amount: string | null;
  quantity: number | null;
  unit: string | null;
  is_staple: number;
  is_custom: number;
  checked: number;
  checked_quantity: number | null;
  updated_at: string;
  deleted_at: string | null;
}
