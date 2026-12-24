# Scalpin architecture map

This map describes the tracked repository as it exists today. The admin and client pages support both local/demo behavior and a Supabase-backed live mode. The live reporting EA remains external; the repository includes a read-only MT5 mirror and a separate MT5 position copier.

## Runtime flow

```mermaid
flowchart LR
  admin["Administrator"]
  client["Trading client"]

  subgraph apps["Standalone HTML applications"]
    adminApp["Admin console<br/>admin-index.html"]
    clientApp["Client control center<br/>client-index.html"]
    adminTrades["Admin trade monitor<br/>admin-trades.html"]
    clientTrades["Client trade details<br/>client-trades.html"]
  end

  subgraph cloudflare["Cloudflare"]
    adminWorker["Admin static assets Worker<br/>admin.scalpinea.com"]
  end

  subgraph supabase["Supabase project"]
    auth["Supabase Auth"]
    api["PostgREST + database RPC"]
    db[("PostgreSQL<br/>accounts · positions · trades<br/>admins · client_sessions · market quote cache")]
  end

  ea["External live trading/reporting EA"]
  mirror["Read-only MT5 mirror<br/>mt5/ScalpinMirror.mq5"]
  copier["MT5 DB position copier<br/>mt5/ScalpinExecutor.mq5"]
  market["Market data APIs<br/>Binance · open.er-api"]
  marketWorker["Simulation market worker<br/>Supabase Edge Function"]
  twelveData["Twelve Data<br/>real-time forex"]

  admin -->|"HTTPS"| adminWorker
  adminWorker --> adminApp
  admin --> adminTrades
  client --> clientApp
  client --> clientTrades

  adminApp -->|"sign-in + account CRUD/read"| auth
  adminApp -->|"accounts, positions, trades"| api
  adminTrades -->|"sign-in + read-only tables"| auth
  adminTrades -->|"accounts, positions, trades"| api

  clientApp -->|"client_login · client_state<br/>client_save_settings · client_set_run<br/>client_demo_report · client_set_simulation_run"| api
  clientTrades -->|"client_login · client_state"| api
  mirror -->|"client_login · client_state"| api
  copier -->|"client_login · client_state"| api
  ea -->|"ea_poll: fetch run/settings/command"| api
  ea -->|"ea_report: submit balance/positions/trades"| api

  auth --> api
  api -->|"SQL functions + table access"| db
  clientApp -->|"direct market feeds for other modes / fallback"| market
  clientApp -->|"allowlisted simulation session + shared quote request"| marketWorker
  marketWorker -->|"server-held API key"| twelveData
  marketWorker -->|"shared crypto and optional silver sources"| market
  marketWorker -->|"validate session; claim/publish shared quote cache"| api

  subgraph build["Android build"]
    source["Root HTML/config + admin/client package manifests"]
    action["GitHub Actions<br/>.github/workflows/android.yml"]
    codemagic["Codemagic<br/>codemagic.yaml"]
    apk["Admin and client debug APK artifacts"]
    source --> action --> apk
    source --> codemagic --> apk
  end
```

In live mode, the client UI polls `client_state`; the website polls every two seconds and earlier APK builds every four seconds. Trade execution and trade reporting for the connected Scalpin account are expected to happen in the external EA. The read-only mirror displays that RPC's results. The separate DB copier also reads `client_state` and reconciles positions on its attached MT5 account; it does not report those copied trades back to Scalpin. In demo and live-mode simulation, one connected client holds a renewable database lease and writes simulation state while all client versions read the shared state through `client_state`. Earlier APK builds renew the lease through a compatibility RPC. The simulation stops advancing when no client is open. The market-data requests feed the client page and are not the source of live account positions.

## Repository map

| Area | Files | Responsibility |
| --- | --- | --- |
| Admin app | `admin-index.html`; `.github/scripts/build-cloudflare-admin.mjs`; `cloudflare-admin/wrangler.jsonc` | Admin login, client/account management, settings, orders, analytics, ledger; local demo or live Supabase mode. The separate `scalpin-admin` Worker serves it at `admin.scalpinea.com`. |
| Client app | `client-index.html` | Client login, strategy controls, settings, positions, analytics and ledger; local simulation or live Supabase mode. |
| Trade details | `admin-trades.html`, `client-trades.html` | Separate read views backed by Supabase; the client view uses `client_login` and `client_state`. |
| MT5 mirror | `mt5/ScalpinMirror.mq5` | Read-only MT5 panel backed by `client_login` and `client_state`; no order execution or report writes. |
| MT5 copier | `mt5/ScalpinExecutor.mq5` | Demo-only-by-default MT5 position copier backed by `client_login` and `client_state`; reconciles copied trades locally. |
| Backend schema and API | `setup.sql`; `supabase/functions/simulation-market-worker/index.ts`; `supabase/config.toml` | RLS-protected shared market quote cache with a database refresh lease, plus a server-side Twelve Data proxy restricted to allowlisted demo/simulation sessions. |
| Android packaging | `admin/package.json`, `admin/package-lock.json`, `client/package.json`, `client/package-lock.json`; matching `*-capacitor.config.json` | Separate Capacitor 9 dependencies, reproducible Node 24 installs and app IDs; Android minimum is API 26. |
| CI | `.github/workflows/android.yml`, `codemagic.yaml`, `.github/scripts/` | GitHub Actions builds debug APKs and signed Android App Bundles; Codemagic builds debug APKs plus upload-key-signed release APKs and Play App Bundles for both apps. |
| Additional workflow-like file | `build-apks.yml` | Root-level YAML; GitHub Actions only discovers workflow files under `.github/workflows/`. |
| Project notes | `README.md` | Setup and trade-detail notes. |

Both Android workflows package only `admin-index.html` or `client-index.html`; the separate trade-detail pages are not included in the APKs. The Codemagic Play release workflow produces AABs and directly installable release APKs signed with the configured upload keystore; the keystore is not committed. Google Play App Signing separately signs the APKs generated from uploaded AABs.

Demo mode and the live-mode simulation placeholder are per account. The admin enables them through authenticated RPCs; the client app simulates and reports activity to `demo_state`, `demo_positions`, and `demo_trades`. The status is shown with a small amber dot rather than a visible banner or mode label. Enabling the live-mode placeholder sends a close-all request, keeps EA polling stopped, and ignores live EA reports. Verify the broker account is flat before enabling: an offline EA cannot receive the close command, and Supabase cannot check unreported broker positions. Both simulation modes require the client app to be open and connected, and their data is never included in live client state or live tables. Re-run `setup.sql` in Supabase before enabling either mode.

## Dependency graph coverage

GitHub's repository dependency graph is enabled. It currently detects four GitHub Actions dependencies from `.github/workflows/android.yml`. The admin and client now each have standard `package.json` and `package-lock.json` files in their own directory; once pushed, GitHub can index their npm dependency trees separately.

## Structurizr model

[`architecture.dsl`](architecture.dsl) is the corresponding C4 model-as-code source. It defines a system-context view and a container view, including the external Supabase, market-data, EA, and GitHub Actions systems.
