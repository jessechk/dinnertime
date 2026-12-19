import type { AuthContext, Env } from './types.js';

const PBKDF2_ITERATIONS = 100_000;
const SESSION_DAYS = 180;

// Lightweight per-isolate rate limit for auth endpoints (supplement with Cloudflare WAF rules in prod)
const authAttempts = new Map<string, { count: number; resetAt: number }>();

export function nowIso(): string {
  return new Date().toISOString();
}

export function checkAuthRateLimit(ip: string, maxAttempts = 15, windowMs = 60_000): boolean {
  const now = Date.now();
  const entry = authAttempts.get(ip);
  if (!entry || entry.resetAt <= now) {
    authAttempts.set(ip, { count: 1, resetAt: now + windowMs });
    return true;
  }
  entry.count += 1;
  return entry.count <= maxAttempts;
}

function toHex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

function fromHex(hex: string): Uint8Array {
  const bytes = new Uint8Array(hex.length / 2);
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return bytes;
}

function timingSafeEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i]! ^ b[i]!;
  }
  return diff === 0;
}

export function randomToken(byteLength = 32): string {
  const bytes = new Uint8Array(byteLength);
  crypto.getRandomValues(bytes);
  return toHex(bytes);
}

export async function sha256Hex(value: string): Promise<string> {
  const data = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest('SHA-256', data);
  return toHex(new Uint8Array(digest));
}

export async function hashPassword(password: string): Promise<string> {
  const salt = new Uint8Array(16);
  crypto.getRandomValues(salt);
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(password),
    'PBKDF2',
    false,
    ['deriveBits']
  );
  const bits = await crypto.subtle.deriveBits(
    { name: 'PBKDF2', hash: 'SHA-256', salt, iterations: PBKDF2_ITERATIONS },
    key,
    256
  );
  return `pbkdf2$${PBKDF2_ITERATIONS}$${toHex(salt)}$${toHex(new Uint8Array(bits))}`;
}

export async function verifyPassword(password: string, stored: string): Promise<boolean> {
  const parts = stored.split('$');
  if (parts.length !== 4 || parts[0] !== 'pbkdf2') return false;
  const iterations = Number(parts[1]);
  if (!Number.isFinite(iterations) || iterations < 10_000) return false;
  const salt = fromHex(parts[2]!);
  const expected = fromHex(parts[3]!);

  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(password),
    'PBKDF2',
    false,
    ['deriveBits']
  );
  const bits = await crypto.subtle.deriveBits(
    { name: 'PBKDF2', hash: 'SHA-256', salt, iterations },
    key,
    expected.length * 8
  );
  return timingSafeEqual(new Uint8Array(bits), expected);
}

export async function createSession(
  env: Env,
  memberId: string,
  householdId: string,
  deviceName?: string
): Promise<{ token: string; expiresAt: string }> {
  const token = randomToken(32);
  const tokenHash = await sha256Hex(token);
  const now = nowIso();
  const expiresAt = new Date(Date.now() + SESSION_DAYS * 86_400_000).toISOString();

  await env.DB.prepare(
    'INSERT INTO sessions (token_hash, member_id, household_id, device_name, created_at, last_used_at, expires_at) VALUES (?, ?, ?, ?, ?, ?, ?)'
  )
    .bind(tokenHash, memberId, householdId, deviceName ?? null, now, now, expiresAt)
    .run();

  return { token, expiresAt };
}

export async function requireAuth(request: Request, env: Env): Promise<AuthContext | null> {
  const header = request.headers.get('Authorization') ?? '';
  const match = header.match(/^Bearer\s+(.+)$/i);
  if (!match) return null;

  const tokenHash = await sha256Hex(match[1]!.trim());
  const row = await env.DB.prepare(
    `SELECT s.member_id, s.household_id, s.expires_at, m.email, m.display_name, m.role, m.unit_system
     FROM sessions s
     JOIN members m ON m.id = s.member_id
     WHERE s.token_hash = ?`
  )
    .bind(tokenHash)
    .first<{
      member_id: string;
      household_id: string;
      expires_at: string;
      email: string;
      display_name: string;
      role: 'owner' | 'member';
      unit_system: 'US' | 'metric';
    }>();

  if (!row) return null;
  if (new Date(row.expires_at).getTime() <= Date.now()) {
    await env.DB.prepare('DELETE FROM sessions WHERE token_hash = ?').bind(tokenHash).run();
    return null;
  }

  return {
    memberId: row.member_id,
    householdId: row.household_id,
    email: row.email,
    displayName: row.display_name,
    role: row.role,
    unitSystem: row.unit_system,
  };
}
