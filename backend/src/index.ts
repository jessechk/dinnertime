import {
  checkAuthRateLimit,
  createSession,
  hashPassword,
  nowIso,
  randomToken,
  requireAuth,
  sha256Hex,
  verifyPassword,
} from './auth.js';
import {
  combineGroceries,
  normalizeIngredientKey,
  resolveCheckedState,
  type ExistingGroceryState,
  type PlannedIngredient,
} from './grocery.js';
import type { AuthContext, Env, GroceryItemRow, RecipeIngredientJson } from './types.js';

function json(data: unknown, status = 200, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', ...headers },
  });
}

function error(message: string, status = 400): Response {
  return json({ error: message }, status);
}

async function readJson<T>(request: Request): Promise<T | null> {
  try {
    return (await request.json()) as T;
  } catch {
    return null;
  }
}

async function rebuildWeekGroceries(env: Env, householdId: string, weekStart: string): Promise<GroceryItemRow[]> {
  const now = nowIso();

  // 1. Load only the planned meals for this week + their recipe JSON (typically 5-7 rows)
  const { results: mealRows } = await env.DB.prepare(
    `SELECT pm.servings, r.base_servings, r.ingredients_json
     FROM planned_meals pm
     JOIN recipes r ON r.id = pm.recipe_id
     WHERE pm.household_id = ? AND pm.week_start = ? AND pm.deleted_at IS NULL`
  )
    .bind(householdId, weekStart)
    .all<{
      servings: number;
      base_servings: number;
      ingredients_json: string;
    }>();

  // 2. Load canonical departments, household overrides, and existing grocery state
  const [{ results: globalDepts }, { results: householdDepts }, { results: existingRows }] = await Promise.all([
    env.DB.prepare('SELECT name, department FROM ingredients').all<{ name: string; department: string }>(),
    env.DB.prepare('SELECT ingredient_name, department FROM household_ingredient_aisles WHERE household_id = ?')
      .bind(householdId)
      .all<{ ingredient_name: string; department: string }>(),
    env.DB.prepare('SELECT * FROM grocery_items WHERE household_id = ? AND week_start = ?')
      .bind(householdId, weekStart)
      .all<GroceryItemRow>(),
  ]);

  const deptMap = new Map<string, string>();
  for (const d of globalDepts) deptMap.set(normalizeIngredientKey(d.name), d.department);
  for (const d of householdDepts) deptMap.set(normalizeIngredientKey(d.ingredient_name), d.department);

  const planned: PlannedIngredient[] = [];
  for (const meal of mealRows) {
    const ings = JSON.parse(meal.ingredients_json) as RecipeIngredientJson[];
    for (const ing of ings) {
      planned.push({
        ingredientName: ing.name,
        quantity: ing.quantity,
        unit: ing.unit,
        packageSize: ing.package_size,
        staple: Boolean(ing.staple),
        servings: meal.servings,
        baseServings: meal.base_servings,
      });
    }
  }

  const combined = combineGroceries(planned, (k) => deptMap.get(k) ?? 'Other');

  const existingByKey = new Map<string, GroceryItemRow>();
  for (const row of existingRows) {
    existingByKey.set(row.item_key, row);
  }

  const nextKeys = new Set(combined.map((c) => c.itemKey));
  const statements: D1PreparedStatement[] = [];

  // Soft-delete generated items no longer needed (keeps custom items untouched and notifies offline devices)
  for (const row of existingRows) {
    if (row.is_custom === 0 && row.deleted_at === null && !nextKeys.has(row.item_key)) {
      statements.push(
        env.DB.prepare('UPDATE grocery_items SET deleted_at = ?, updated_at = ? WHERE id = ?').bind(now, now, row.id)
      );
    }
  }

  // Upsert combined items while preserving checkmarks (Rule 5)
  for (const item of combined) {
    const prevRow = existingByKey.get(item.itemKey);
    const prevState: ExistingGroceryState | undefined =
      prevRow && prevRow.deleted_at === null
        ? {
            itemKey: prevRow.item_key,
            checked: prevRow.checked === 1,
            checkedQuantity: prevRow.checked_quantity,
            isCustom: prevRow.is_custom === 1,
          }
        : undefined;
    const { checked, checkedQuantity } = resolveCheckedState(prevState, item.quantity);

    statements.push(
      env.DB.prepare(
        `INSERT INTO grocery_items
          (id, household_id, week_start, item_key, ingredient_name, department, display_amount, quantity, unit, is_staple, is_custom, checked, checked_quantity, updated_at, deleted_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, NULL)
         ON CONFLICT (household_id, week_start, item_key) DO UPDATE SET
           ingredient_name = excluded.ingredient_name,
           department = excluded.department,
           display_amount = excluded.display_amount,
           quantity = excluded.quantity,
           unit = excluded.unit,
           is_staple = excluded.is_staple,
           checked = excluded.checked,
           checked_quantity = excluded.checked_quantity,
           updated_at = excluded.updated_at,
           deleted_at = NULL`
      ).bind(
        prevRow?.id ?? crypto.randomUUID(),
        householdId,
        weekStart,
        item.itemKey,
        item.ingredientName,
        item.department,
        item.displayAmount,
        item.quantity,
        item.unit,
        item.isStaple ? 1 : 0,
        checked ? 1 : 0,
        checkedQuantity,
        now
      )
    );
  }

  if (statements.length > 0) {
    await env.DB.batch(statements);
  }

  const { results: updated } = await env.DB.prepare(
    'SELECT * FROM grocery_items WHERE household_id = ? AND week_start = ? AND deleted_at IS NULL ORDER BY department, ingredient_name'
  )
    .bind(householdId, weekStart)
    .all<GroceryItemRow>();
  return updated;
}

async function handleAuth(request: Request, env: Env, pathname: string): Promise<Response | null> {
  const ip = request.headers.get('CF-Connecting-IP') ?? 'local';

  // First-time household bootstrap (only works when no households exist, or with BOOTSTRAP_SECRET)
  if (request.method === 'POST' && pathname === '/api/auth/bootstrap') {
    if (!checkAuthRateLimit(ip)) return error('Too many requests', 429);
    const body = await readJson<{
      householdName?: string;
      email?: string;
      displayName?: string;
      password?: string;
      deviceName?: string;
      bootstrapSecret?: string;
    }>(request);
    if (!body?.email || !body.password || !body.displayName || !body.householdName) {
      return error('householdName, email, displayName, and password are required');
    }
    if (body.password.length < 8) return error('Password must be at least 8 characters');

    const countRow = await env.DB.prepare('SELECT COUNT(*) as c FROM households').first<{ c: number }>();
    if ((countRow?.c ?? 0) > 0) {
      if (!env.BOOTSTRAP_SECRET || body.bootstrapSecret !== env.BOOTSTRAP_SECRET) {
        return error('Bootstrap disabled; use an invite code to join', 403);
      }
    }

    const now = nowIso();
    const householdId = crypto.randomUUID();
    const memberId = crypto.randomUUID();
    const passwordHash = await hashPassword(body.password);

    await env.DB.batch([
      env.DB.prepare('INSERT INTO households (id, name, created_at) VALUES (?, ?, ?)').bind(
        householdId,
        body.householdName.trim(),
        now
      ),
      env.DB.prepare(
        'INSERT INTO members (id, household_id, email, display_name, password_hash, role, unit_system, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'
      ).bind(
        memberId,
        householdId,
        body.email.trim().toLowerCase(),
        body.displayName.trim(),
        passwordHash,
        'owner',
        'US',
        now
      ),
    ]);

    const session = await createSession(env, memberId, householdId, body.deviceName);
    return json({ token: session.token, expiresAt: session.expiresAt, householdId, memberId }, 201);
  }

  // Register via household invite code (no public sign-up)
  if (request.method === 'POST' && pathname === '/api/auth/register') {
    if (!checkAuthRateLimit(ip)) return error('Too many requests', 429);
    const body = await readJson<{
      inviteCode?: string;
      email?: string;
      displayName?: string;
      password?: string;
      deviceName?: string;
    }>(request);
    if (!body?.inviteCode || !body.email || !body.displayName || !body.password) {
      return error('inviteCode, email, displayName, and password are required');
    }
    if (body.password.length < 8) return error('Password must be at least 8 characters');

    const invite = await env.DB.prepare(
      'SELECT code, household_id, expires_at, used_by FROM invite_codes WHERE code = ?'
    )
      .bind(body.inviteCode.trim())
      .first<{ code: string; household_id: string; expires_at: string; used_by: string | null }>();

    if (!invite || invite.used_by || new Date(invite.expires_at).getTime() <= Date.now()) {
      return error('Invalid or expired invite code', 403);
    }

    const now = nowIso();
    const memberId = crypto.randomUUID();
    const passwordHash = await hashPassword(body.password);

    try {
      await env.DB.batch([
        env.DB.prepare(
          'INSERT INTO members (id, household_id, email, display_name, password_hash, role, unit_system, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'
        ).bind(
          memberId,
          invite.household_id,
          body.email.trim().toLowerCase(),
          body.displayName.trim(),
          passwordHash,
          'member',
          'US',
          now
        ),
        env.DB.prepare('UPDATE invite_codes SET used_by = ?, used_at = ? WHERE code = ?').bind(
          memberId,
          now,
          invite.code
        ),
      ]);
    } catch {
      return error('Email already registered', 409);
    }

    const session = await createSession(env, memberId, invite.household_id, body.deviceName);
    return json({ token: session.token, expiresAt: session.expiresAt, householdId: invite.household_id, memberId }, 201);
  }

  if (request.method === 'POST' && pathname === '/api/auth/login') {
    if (!checkAuthRateLimit(ip)) return error('Too many requests', 429);
    const body = await readJson<{ email?: string; password?: string; deviceName?: string }>(request);
    if (!body?.email || !body.password) return error('email and password are required');

    const member = await env.DB.prepare(
      'SELECT id, household_id, password_hash, display_name, role, unit_system FROM members WHERE email = ?'
    )
      .bind(body.email.trim().toLowerCase())
      .first<{
        id: string;
        household_id: string;
        password_hash: string;
        display_name: string;
        role: string;
        unit_system: string;
      }>();

    if (!member || !(await verifyPassword(body.password, member.password_hash))) {
      return error('Invalid credentials', 401);
    }

    const session = await createSession(env, member.id, member.household_id, body.deviceName);
    return json({
      token: session.token,
      expiresAt: session.expiresAt,
      member: {
        id: member.id,
        householdId: member.household_id,
        displayName: member.display_name,
        role: member.role,
        unitSystem: member.unit_system,
      },
    });
  }

  if (request.method === 'POST' && pathname === '/api/auth/logout') {
    const header = request.headers.get('Authorization') ?? '';
    const match = header.match(/^Bearer\s+(.+)$/i);
    if (match) {
      const tokenHash = await sha256Hex(match[1]!.trim());
      await env.DB.prepare('DELETE FROM sessions WHERE token_hash = ?').bind(tokenHash).run();
    }
    return json({ ok: true });
  }

  return null;
}

async function handleAuthed(request: Request, env: Env, url: URL, auth: AuthContext): Promise<Response> {
  const { pathname } = url;

  if (pathname === '/api/me') {
    if (request.method === 'GET') {
      const { results: members } = await env.DB.prepare(
        'SELECT id, display_name, role, unit_system FROM members WHERE household_id = ? ORDER BY created_at'
      )
        .bind(auth.householdId)
        .all();
      return json({ user: auth, householdMembers: members });
    }
    if (request.method === 'PATCH') {
      const body = await readJson<{ displayName?: string; unitSystem?: 'US' | 'metric' }>(request);
      if (!body) return error('Invalid JSON');
      const nextName = body.displayName?.trim() || auth.displayName;
      const nextUnits = body.unitSystem === 'metric' || body.unitSystem === 'US' ? body.unitSystem : auth.unitSystem;
      await env.DB.prepare('UPDATE members SET display_name = ?, unit_system = ? WHERE id = ?')
        .bind(nextName, nextUnits, auth.memberId)
        .run();
      return json({ ok: true, displayName: nextName, unitSystem: nextUnits });
    }
  }

  if (request.method === 'POST' && pathname === '/api/auth/invites') {
    const code = randomToken(8);
    const now = nowIso();
    const expiresAt = new Date(Date.now() + 7 * 86_400_000).toISOString();
    await env.DB.prepare(
      'INSERT INTO invite_codes (code, household_id, created_by, created_at, expires_at) VALUES (?, ?, ?, ?, ?)'
    )
      .bind(code, auth.householdId, auth.memberId, now, expiresAt)
      .run();
    return json({ code, expiresAt }, 201);
  }

  // Private R2 photo delivery (GET /api/photos/hero/<id> or /api/photos/thumb/<id>)
  const photoMatch = pathname.match(/^\/api\/photos\/(hero|thumb)\/([a-z0-9-]+)$/);
  if (request.method === 'GET' && photoMatch) {
    const [, variant, id] = photoMatch;
    const key = `${variant}/${id}.webp`;
    const object = await env.PHOTOS.get(key);
    if (!object) return error('Photo not found', 404);

    const headers = new Headers();
    object.writeHttpMetadata(headers);
    headers.set('Content-Type', 'image/webp');
    headers.set('ETag', object.httpEtag);
    headers.set('Cache-Control', 'private, max-age=31536000, immutable');
    return new Response(object.body, { headers });
  }

  // Fast 1-request initial catalogue download from R2 (prebuilt gzipped bundle)
  if (request.method === 'GET' && pathname === '/api/catalogue.json.gz') {
    const object = await env.PHOTOS.get('catalogue/catalogue-v1.json.gz');
    if (!object) return error('Catalogue bundle not uploaded yet; use /api/recipes', 404);
    const headers = new Headers();
    headers.set('Content-Type', 'application/json; charset=utf-8');
    headers.set('Content-Encoding', 'gzip');
    headers.set('ETag', object.httpEtag);
    headers.set('Cache-Control', 'private, max-age=86400');
    return new Response(object.body, { headers, encodeBody: 'manual' });
  }

  // Unified offline delta sync for all household state since a timestamp
  if (request.method === 'GET' && pathname === '/api/sync') {
    const since = url.searchParams.get('since') ?? '1970-01-01T00:00:00.000Z';
    const serverTime = nowIso();
    const [favorites, ratings, notes, plannedMeals, groceryItems, cookHistory, aisleOverrides] = await Promise.all([
      env.DB.prepare('SELECT * FROM favorites WHERE household_id = ? AND updated_at > ?')
        .bind(auth.householdId, since)
        .all(),
      env.DB.prepare('SELECT * FROM ratings WHERE member_id = ? AND updated_at > ?')
        .bind(auth.memberId, since)
        .all(),
      env.DB.prepare(
        `SELECT n.*, m.display_name as author_name
         FROM notes n JOIN members m ON m.id = n.author_id
         WHERE n.household_id = ? AND n.updated_at > ?`
      )
        .bind(auth.householdId, since)
        .all(),
      env.DB.prepare('SELECT * FROM planned_meals WHERE household_id = ? AND updated_at > ?')
        .bind(auth.householdId, since)
        .all(),
      env.DB.prepare('SELECT * FROM grocery_items WHERE household_id = ? AND updated_at > ?')
        .bind(auth.householdId, since)
        .all(),
      env.DB.prepare('SELECT * FROM cook_history WHERE household_id = ? AND updated_at > ?')
        .bind(auth.householdId, since)
        .all(),
      env.DB.prepare('SELECT * FROM household_ingredient_aisles WHERE household_id = ? AND updated_at > ?')
        .bind(auth.householdId, since)
        .all(),
    ]);

    return json({
      serverTime,
      favorites: favorites.results,
      ratings: ratings.results,
      notes: notes.results,
      plannedMeals: plannedMeals.results,
      groceryItems: groceryItems.results,
      cookHistory: cookHistory.results,
      aisleOverrides: aisleOverrides.results,
    });
  }

  // Delta sync for recipes (returns full ingredients_json + steps_json in 1 query)
  if (request.method === 'GET' && pathname === '/api/recipes') {
    const since = url.searchParams.get('since') ?? '1970-01-01T00:00:00.000Z';
    const limit = Math.min(Number(url.searchParams.get('limit') ?? 250), 500);
    const offset = Math.max(Number(url.searchParams.get('offset') ?? 0), 0);

    const { results } = await env.DB.prepare(
      `SELECT id, household_id, name, category, description, cuisine, keywords_json, dietary_json,
              base_servings, unit_system, amounts_quality, time_minutes,
              ingredients_json, steps_json, cookware_json, nutrition_json,
              photo_key, photo_palette_json, source, updated_at, deleted_at
       FROM recipes
       WHERE (household_id IS NULL OR household_id = ?) AND updated_at >= ?
       ORDER BY id
       LIMIT ? OFFSET ?`
    )
      .bind(auth.householdId, since, limit, offset)
      .all();

    return json({ recipes: results, count: results.length, nextOffset: offset + results.length });
  }

  // Single recipe
  const recipeMatch = pathname.match(/^\/api\/recipes\/([a-z0-9-]+)$/);
  if (request.method === 'GET' && recipeMatch) {
    const id = recipeMatch[1]!;
    const recipe = await env.DB.prepare(
      'SELECT * FROM recipes WHERE id = ? AND (household_id IS NULL OR household_id = ?) AND deleted_at IS NULL'
    )
      .bind(id, auth.householdId)
      .first();
    if (!recipe) return error('Recipe not found', 404);
    return json({ recipe });
  }

  // Favorites (shared per household, soft delete)
  if (request.method === 'GET' && pathname === '/api/favorites') {
    const { results } = await env.DB.prepare(
      'SELECT recipe_id, added_by, updated_at FROM favorites WHERE household_id = ? AND deleted_at IS NULL'
    )
      .bind(auth.householdId)
      .all();
    return json({ favorites: results });
  }

  const favMatch = pathname.match(/^\/api\/favorites\/([a-z0-9-]+)$/);
  if (favMatch) {
    const recipeId = favMatch[1]!;
    const now = nowIso();
    if (request.method === 'PUT') {
      await env.DB.prepare(
        `INSERT INTO favorites (household_id, recipe_id, added_by, updated_at, deleted_at)
         VALUES (?, ?, ?, ?, NULL)
         ON CONFLICT (household_id, recipe_id) DO UPDATE SET added_by = excluded.added_by, updated_at = excluded.updated_at, deleted_at = NULL`
      )
        .bind(auth.householdId, recipeId, auth.memberId, now)
        .run();
      return json({ ok: true, updatedAt: now });
    }
    if (request.method === 'DELETE') {
      await env.DB.prepare(
        'UPDATE favorites SET deleted_at = ?, updated_at = ? WHERE household_id = ? AND recipe_id = ?'
      )
        .bind(now, now, auth.householdId, recipeId)
        .run();
      return json({ ok: true, updatedAt: now });
    }
  }

  // Ratings (per person, 1-5)
  const ratingMatch = pathname.match(/^\/api\/ratings\/([a-z0-9-]+)$/);
  if (ratingMatch) {
    const recipeId = ratingMatch[1]!;
    const now = nowIso();
    if (request.method === 'PUT') {
      const body = await readJson<{ rating?: number }>(request);
      if (!body?.rating || body.rating < 1 || body.rating > 5 || !Number.isInteger(body.rating)) {
        return error('rating must be an integer between 1 and 5');
      }
      await env.DB.prepare(
        `INSERT INTO ratings (member_id, recipe_id, rating, updated_at, deleted_at)
         VALUES (?, ?, ?, ?, NULL)
         ON CONFLICT (member_id, recipe_id) DO UPDATE SET rating = excluded.rating, updated_at = excluded.updated_at, deleted_at = NULL`
      )
        .bind(auth.memberId, recipeId, body.rating, now)
        .run();
      return json({ ok: true, rating: body.rating, updatedAt: now });
    }
    if (request.method === 'DELETE') {
      await env.DB.prepare('UPDATE ratings SET deleted_at = ?, updated_at = ? WHERE member_id = ? AND recipe_id = ?')
        .bind(now, now, auth.memberId, recipeId)
        .run();
      return json({ ok: true, updatedAt: now });
    }
  }

  // Notes (single shared cross-household note per recipe)
  const notesMatch = pathname.match(/^\/api\/notes\/([a-z0-9-]+)$/);
  if (notesMatch) {
    const recipeId = notesMatch[1]!;
    if (request.method === 'GET') {
      const { results } = await env.DB.prepare(
        `SELECT n.id, n.recipe_id, n.body, n.created_at, n.updated_at
         FROM notes n
         WHERE n.household_id = ? AND n.recipe_id = ? AND n.deleted_at IS NULL
         ORDER BY n.updated_at DESC
         LIMIT 1`
      )
        .bind(auth.householdId, recipeId)
        .all();
      return json({ notes: results });
    }
    if (request.method === 'POST' || request.method === 'PUT') {
      const body = await readJson<{ body?: string }>(request);
      const trimmed = body?.body?.trim() ?? '';
      const now = nowIso();
      if (!trimmed) {
        await env.DB.prepare(
          'UPDATE notes SET deleted_at = ?, updated_at = ? WHERE household_id = ? AND recipe_id = ? AND deleted_at IS NULL'
        )
          .bind(now, now, auth.householdId, recipeId)
          .run();
        return json({ ok: true, deletedAt: now });
      }
      // Replace any previous notes for this recipe so only one household note exists.
      await env.DB.prepare(
        'UPDATE notes SET deleted_at = ?, updated_at = ? WHERE household_id = ? AND recipe_id = ? AND deleted_at IS NULL'
      )
        .bind(now, now, auth.householdId, recipeId)
        .run();
      const id = crypto.randomUUID();
      await env.DB.prepare(
        'INSERT INTO notes (id, household_id, recipe_id, author_id, body, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)'
      )
        .bind(id, auth.householdId, recipeId, auth.memberId, trimmed, now, now)
        .run();
      return json({ id, recipeId, body: trimmed, updatedAt: now }, 201);
    }
    if (request.method === 'DELETE') {
      const now = nowIso();
      await env.DB.prepare(
        'UPDATE notes SET deleted_at = ?, updated_at = ? WHERE household_id = ? AND recipe_id = ? AND deleted_at IS NULL'
      )
        .bind(now, now, auth.householdId, recipeId)
        .run();
      return json({ ok: true });
    }
  }

  // Cook history ("Mark as Cooked")
  if (pathname === '/api/history') {
    if (request.method === 'GET') {
      const { results } = await env.DB.prepare(
        `SELECT ch.*, r.name as recipe_name, r.photo_key, m.display_name as cooked_by_name
         FROM cook_history ch
         JOIN recipes r ON r.id = ch.recipe_id
         JOIN members m ON m.id = ch.cooked_by
         WHERE ch.household_id = ? AND ch.deleted_at IS NULL
         ORDER BY ch.cooked_at DESC
         LIMIT 100`
      )
        .bind(auth.householdId)
        .all();
      return json({ history: results });
    }
    if (request.method === 'POST') {
      const body = await readJson<{ recipeId?: string; servings?: number; cookedAt?: string }>(request);
      if (!body?.recipeId) return error('recipeId is required');
      const id = crypto.randomUUID();
      const now = nowIso();
      await env.DB.prepare(
        'INSERT INTO cook_history (id, household_id, recipe_id, cooked_by, servings, cooked_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)'
      )
        .bind(id, auth.householdId, body.recipeId, auth.memberId, body.servings ?? 4, body.cookedAt ?? now, now)
        .run();
      return json({ id, cookedAt: body.cookedAt ?? now }, 201);
    }
  }

  // Weekly meal plan
  if (request.method === 'GET' && pathname === '/api/plan') {
    const week = url.searchParams.get('week');
    if (!week) return error('week query param (YYYY-MM-DD) is required');
    const { results } = await env.DB.prepare(
      `SELECT pm.*, r.name as recipe_name, r.time_minutes, r.photo_key
       FROM planned_meals pm
       JOIN recipes r ON r.id = pm.recipe_id
       WHERE pm.household_id = ? AND pm.week_start = ? AND pm.deleted_at IS NULL
       ORDER BY pm.scheduled_date IS NULL, pm.scheduled_date, pm.position`
    )
      .bind(auth.householdId, week)
      .all();
    return json({ week, meals: results });
  }

  if (request.method === 'POST' && pathname === '/api/plan/meals') {
    const body = await readJson<{
      weekStart?: string;
      recipeId?: string;
      scheduledDate?: string | null;
      servings?: number;
    }>(request);
    if (!body?.weekStart || !body.recipeId) return error('weekStart and recipeId are required');
    const id = crypto.randomUUID();
    const now = nowIso();
    await env.DB.prepare(
      `INSERT INTO planned_meals (id, household_id, week_start, scheduled_date, recipe_id, servings, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`
    )
      .bind(id, auth.householdId, body.weekStart, body.scheduledDate ?? null, body.recipeId, body.servings ?? 4, now)
      .run();
    const groceries = await rebuildWeekGroceries(env, auth.householdId, body.weekStart);
    return json({ id, groceries }, 201);
  }

  const mealMatch = pathname.match(/^\/api\/plan\/meals\/([a-z0-9-]+)$/);
  if (mealMatch) {
    const mealId = mealMatch[1]!;
    const existing = await env.DB.prepare(
      'SELECT id, week_start, scheduled_date, servings, cooked_at FROM planned_meals WHERE id = ? AND household_id = ? AND deleted_at IS NULL'
    )
      .bind(mealId, auth.householdId)
      .first<{
        id: string;
        week_start: string;
        scheduled_date: string | null;
        servings: number;
        cooked_at: string | null;
      }>();
    if (!existing) return error('Planned meal not found', 404);
    const now = nowIso();

    if (request.method === 'PATCH') {
      const body = await readJson<{
        scheduledDate?: string | null;
        servings?: number;
        cookedAt?: string | null;
      }>(request);
      if (!body) return error('Invalid JSON');
      const nextDate = body.scheduledDate !== undefined ? body.scheduledDate : existing.scheduled_date;
      const nextServings = body.servings ?? existing.servings;
      const nextCooked = body.cookedAt !== undefined ? body.cookedAt : existing.cooked_at;

      await env.DB.prepare(
        'UPDATE planned_meals SET scheduled_date = ?, servings = ?, cooked_at = ?, updated_at = ? WHERE id = ?'
      )
        .bind(nextDate, nextServings, nextCooked, now, mealId)
        .run();
      const groceries = await rebuildWeekGroceries(env, auth.householdId, existing.week_start);
      return json({ ok: true, groceries });
    }

    if (request.method === 'DELETE') {
      await env.DB.prepare('UPDATE planned_meals SET deleted_at = ?, updated_at = ? WHERE id = ?')
        .bind(now, now, mealId)
        .run();
      const groceries = await rebuildWeekGroceries(env, auth.householdId, existing.week_start);
      return json({ ok: true, groceries });
    }
  }

  // Grocery list
  if (request.method === 'GET' && pathname === '/api/groceries') {
    const week = url.searchParams.get('week');
    if (!week) return error('week query param (YYYY-MM-DD) is required');
    const { results } = await env.DB.prepare(
      'SELECT * FROM grocery_items WHERE household_id = ? AND week_start = ? AND deleted_at IS NULL ORDER BY department, ingredient_name'
    )
      .bind(auth.householdId, week)
      .all<GroceryItemRow>();
    return json({ week, items: results });
  }

  if (request.method === 'POST' && pathname === '/api/groceries/custom') {
    const body = await readJson<{ weekStart?: string; name?: string; department?: string; displayAmount?: string }>(
      request
    );
    if (!body?.weekStart || !body.name?.trim()) return error('weekStart and name are required');
    const id = crypto.randomUUID();
    const now = nowIso();
    await env.DB.prepare(
      `INSERT INTO grocery_items
        (id, household_id, week_start, item_key, ingredient_name, department, display_amount, is_custom, updated_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, 1, ?)`
    )
      .bind(
        id,
        auth.householdId,
        body.weekStart,
        `custom:${id}`,
        body.name.trim(),
        body.department?.trim() || 'Other',
        body.displayAmount?.trim() || null,
        now
      )
      .run();
    return json({ id, updatedAt: now }, 201);
  }

  const groceryMatch = pathname.match(/^\/api\/groceries\/([a-z0-9-]+)$/);
  if (groceryMatch) {
    const itemId = groceryMatch[1]!;
    const item = await env.DB.prepare(
      'SELECT * FROM grocery_items WHERE id = ? AND household_id = ? AND deleted_at IS NULL'
    )
      .bind(itemId, auth.householdId)
      .first<GroceryItemRow>();
    if (!item) return error('Grocery item not found', 404);
    const now = nowIso();

    if (request.method === 'PATCH') {
      const body = await readJson<{ checked?: boolean; department?: string }>(request);
      if (!body) return error('Invalid JSON');

      const nextChecked = body.checked !== undefined ? (body.checked ? 1 : 0) : item.checked;
      const nextCheckedQty =
        body.checked === true ? item.quantity : body.checked === false ? null : item.checked_quantity;
      const nextDept = body.department?.trim() || item.department;

      const statements: D1PreparedStatement[] = [
        env.DB.prepare(
          'UPDATE grocery_items SET checked = ?, checked_quantity = ?, department = ?, updated_at = ? WHERE id = ?'
        ).bind(nextChecked, nextCheckedQty, nextDept, now, itemId),
      ];

      // Remember aisle move for future weeks
      if (body.department?.trim() && item.is_custom === 0) {
        statements.push(
          env.DB.prepare(
            `INSERT INTO household_ingredient_aisles (household_id, ingredient_name, department, updated_at)
             VALUES (?, ?, ?, ?)
             ON CONFLICT (household_id, ingredient_name) DO UPDATE SET department = excluded.department, updated_at = excluded.updated_at`
          ).bind(auth.householdId, normalizeIngredientKey(item.ingredient_name), nextDept, now)
        );
      }

      await env.DB.batch(statements);
      return json({ ok: true, updatedAt: now });
    }

    if (request.method === 'DELETE' && item.is_custom === 1) {
      await env.DB.prepare('UPDATE grocery_items SET deleted_at = ?, updated_at = ? WHERE id = ?')
        .bind(now, now, itemId)
        .run();
      return json({ ok: true, updatedAt: now });
    }
  }

  return error('Not found', 404);
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === 'GET' && url.pathname === '/api/health') {
      return json({ ok: true, app: env.APP_NAME });
    }

    const authResponse = await handleAuth(request, env, url.pathname);
    if (authResponse) return authResponse;

    const auth = await requireAuth(request, env);
    if (!auth) return error('Unauthorized', 401);

    return handleAuthed(request, env, url, auth);
  },
} satisfies ExportedHandler<Env>;
