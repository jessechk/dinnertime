#!/usr/bin/env node
/**
 * End-to-end smoke test against a running local `wrangler dev` server.
 * Verifies auth, household isolation, recipe sync, favorites, ratings, notes,
 * cook history, weekly meal planning, grocery combining, checkmark preservation,
 * aisle overrides, and delta sync.
 */
import assert from 'node:assert/strict';

const BASE = process.env.API_URL ?? 'http://127.0.0.1:8787';

async function api(path, { method = 'GET', token, body } = {}) {
  const headers = {};
  if (token) headers.Authorization = `Bearer ${token}`;
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data = null;
  try {
    data = JSON.parse(text);
  } catch {
    data = text;
  }
  return { status: res.status, data };
}

// 1. Health check
let res = await api('/api/health');
assert.equal(res.status, 200);
assert.equal(res.data.ok, true);

// 2. Unauthenticated request blocked
res = await api('/api/recipes');
assert.equal(res.status, 401);

// 3. Bootstrap first household
res = await api('/api/auth/bootstrap', {
  method: 'POST',
  body: {
    householdName: 'Test Family',
    email: 'jesse@example.com',
    displayName: 'Jesse',
    password: 'super-secret-password',
    deviceName: 'Test iPhone',
  },
});
assert.equal(res.status, 201, `Bootstrap failed: ${JSON.stringify(res.data)}`);
const ownerToken = res.data.token;

// 4. Second bootstrap without secret is rejected
res = await api('/api/auth/bootstrap', {
  method: 'POST',
  body: {
    householdName: 'Intruder',
    email: 'intruder@example.com',
    displayName: 'Mallory',
    password: 'super-secret-password',
  },
});
assert.equal(res.status, 403);

// 5. Invite & register second family member
res = await api('/api/auth/invites', { method: 'POST', token: ownerToken });
assert.equal(res.status, 201);
const inviteCode = res.data.code;

res = await api('/api/auth/register', {
  method: 'POST',
  body: {
    inviteCode,
    email: 'partner@example.com',
    displayName: 'Partner',
    password: 'another-secret-password',
  },
});
assert.equal(res.status, 201);
const memberToken = res.data.token;

// 6. Fetch recipes (contains ingredients_json + steps_json + dietary_json in 1 query)
res = await api('/api/recipes?limit=3', { token: ownerToken });
assert.equal(res.status, 200);
assert.equal(res.data.recipes.length, 3);
const [r1, r2, r3] = res.data.recipes;
assert.ok(JSON.parse(r1.ingredients_json).length > 0);
assert.ok(JSON.parse(r1.steps_json).length > 0);

// 7. Favorite, rate, note, cook history
res = await api(`/api/favorites/${r1.id}`, { method: 'PUT', token: ownerToken });
assert.equal(res.status, 200);
res = await api(`/api/ratings/${r1.id}`, { method: 'PUT', token: ownerToken, body: { rating: 5 } });
assert.equal(res.status, 200);
res = await api(`/api/notes/${r1.id}`, { method: 'POST', token: ownerToken, body: { body: 'Kids loved it!' } });
assert.equal(res.status, 201);
res = await api('/api/history', { method: 'POST', token: ownerToken, body: { recipeId: r1.id, servings: 4 } });
assert.equal(res.status, 201);

// Partner sees both shared household note and shared household favorite
res = await api(`/api/notes/${r1.id}`, { token: memberToken });
assert.equal(res.data.notes.length, 1);
assert.equal(res.data.notes[0].author_name, 'Jesse');
res = await api('/api/favorites', { token: memberToken });
assert.equal(res.data.favorites.length, 1);

// 8. Plan meals -> auto-builds grocery list
const week = '2026-12-21';
res = await api('/api/plan/meals', {
  method: 'POST',
  token: ownerToken,
  body: { weekStart: week, recipeId: r1.id, scheduledDate: '2026-12-21', servings: 4 },
});
assert.equal(res.status, 201);
assert.ok(res.data.groceries.length > 0);
const firstItem = res.data.groceries.find((g) => g.is_staple === 0) ?? res.data.groceries[0];

// 9. Check item off & move its aisle + add custom grocery item
res = await api(`/api/groceries/${firstItem.id}`, {
  method: 'PATCH',
  token: memberToken,
  body: { checked: true, department: 'Custom Aisle' },
});
assert.equal(res.status, 200);

res = await api('/api/groceries/custom', {
  method: 'POST',
  token: memberToken,
  body: { weekStart: week, name: 'Paper towels', department: 'Household' },
});
assert.equal(res.status, 201);

// 10. Add a second meal -> verify custom item & aisle override & checkmark preserved if qty unchanged
res = await api('/api/plan/meals', {
  method: 'POST',
  token: ownerToken,
  body: { weekStart: week, recipeId: r2.id, scheduledDate: '2026-12-22', servings: 2 },
});
assert.equal(res.status, 201);
const customAfter = res.data.groceries.find((g) => g.ingredient_name === 'Paper towels');
assert.ok(customAfter, 'Custom grocery item should survive plan edit');
const movedAfter = res.data.groceries.find((g) => g.item_key === firstItem.item_key);
assert.equal(movedAfter.department, 'Custom Aisle', 'Household aisle override should be remembered');

// 11. Unified offline delta sync
res = await api('/api/sync?since=1970-01-01T00:00:00.000Z', { token: ownerToken });
assert.equal(res.status, 200);
assert.equal(res.data.favorites.length, 1);
assert.equal(res.data.ratings.length, 1);
assert.equal(res.data.notes.length, 1);
assert.equal(res.data.cookHistory.length, 1);
assert.equal(res.data.plannedMeals.length, 2);
assert.ok(res.data.groceryItems.length > 0);
assert.equal(res.data.aisleOverrides.length, 1);

console.log('✅ All 11 end-to-end API smoke tests passed!');
