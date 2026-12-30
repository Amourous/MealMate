import { createClient } from '@neon/neon-js/supabase';

// Public Neon Auth + Data API endpoints (not secrets). Override via
// VITE_NEON_AUTH_URL / VITE_NEON_DATA_API_URL in Netlify or a local .env.
const DEFAULT_NEON_AUTH_URL =
    'https://ep-divine-feather-bhjpqfd0.neonauth.c-10.eu-central-1.aws.neon.tech/neondb/auth';
const DEFAULT_NEON_DATA_API_URL =
    'https://ep-divine-feather-bhjpqfd0.apirest.c-10.eu-central-1.aws.neon.tech/neondb/rest/v1';

const authUrl = import.meta.env.VITE_NEON_AUTH_URL || DEFAULT_NEON_AUTH_URL;
const dataApiUrl = import.meta.env.VITE_NEON_DATA_API_URL || DEFAULT_NEON_DATA_API_URL;

// Neon Auth (Better Auth) + Neon Data API (PostgREST) behind the
// Supabase-compatible client API the service layer already uses.
// allowAnonymous lets signed-out visitors read public/community recipes
// (RLS grants the `anonymous` role SELECT on public rows only).
export const neon = createClient({
    auth: { url: authUrl, allowAnonymous: true },
    dataApi: { url: dataApiUrl },
});

// Backwards-compatible alias: existing callers import { supabase }.
export const supabase = neon;
