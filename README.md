# Scalpin (flat layout)
Files live in the repo root. The workflow (`.github/workflows/build-apks.yml`) assembles each app at build time.

## Trade detail views
- Admin monitor: [admin-trades.html](admin-trades.html) — administrator sign-in, client filtering, open positions, and closed trade history.
- Client monitor: [client-trades.html](client-trades.html) — client sign-in, open positions, and reported closed trades.

These are standalone companion pages on the `copilot/admin-trade-details` branch; the existing `admin-index.html` and `client-index.html` entrypoints remain unchanged. Live mode requires the configured Supabase project and authenticated access. Only fields returned by the database/API can be displayed; exit price and other unreported trade properties are not available in the current client-state RPC.

Secrets needed for APK builds: `SUPABASE_URL`, `SUPABASE_ANON_KEY` (use the `sb_publishable_` key). Run: Actions > Build APKs > Run workflow.
