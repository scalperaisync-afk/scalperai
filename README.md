# Scalpin (flat app layout)
HTML entrypoints and Capacitor configuration live in the repo root; the npm manifests and lockfiles are separated into `admin/` and `client/`. See [ARCHITECTURE.md](ARCHITECTURE.md) for the Mermaid runtime map and [architecture.dsl](architecture.dsl) for the Structurizr C4 model.

The GitHub Actions workflow at `.github/workflows/android.yml` assembles the admin and client apps from their root-level HTML entrypoints. Their Capacitor 9 manifests and lockfiles are kept separately in `admin/` and `client/`; builds use Node 24, JDK 21, and `npm ci` to install the locked dependency versions. Capacitor 9 requires Android 8.0/API 26 or newer, so Android 10+ devices are above the app's minimum OS level.

The root-level `codemagic.yaml` defines the **Scalpin Android APKs** workflow. It builds debug APKs for both apps and uses the same Supabase placeholder injection as GitHub Actions. In Codemagic, create an environment variable group named `scalpin-supabase` with `SUPABASE_URL` (an `https://` project URL) and `SUPABASE_ANON_KEY` (the public anon/publishable key), then add that group to the application. Do not use a Supabase service-role key in a client build. The artifacts are named `scalpin-admin-debug.apk` and `scalpin-client-debug.apk`.

## Cloudflare Worker client web app

The client app is deployed as static assets on the existing Cloudflare Worker named **scalperai**. The build script at `.github/scripts/build-cloudflare-client.mjs` copies `client-index.html`, its logo, PWA manifest, service worker, install helper, and app icons into `dist/`, then injects the configured Supabase URL and public anon key using the same validation helper as the Android builds. It does not publish the admin app, the trade-detail pages, or the repository source tree. The Worker serves those files at its existing `bot.scalpinea.com` domain; this deployment change does not alter the client’s Supabase RPCs or the APKs. Android and supported desktop browsers can install it from the browser prompt or menu; on iPhone/iPad, use Safari Share → Add to Home Screen. The service worker caches only the app shell and icons for offline launch; trading data still requires a connection.

1. In Cloudflare **Workers & Pages**, open the existing **scalperai** Worker connected to this GitHub repository. Set the production branch to `main`, the framework preset to **None**, the root directory to `/`, the build command to `node .github/scripts/build-cloudflare-client.mjs`, and the deploy command to `npx wrangler deploy`. The checked-in `wrangler.jsonc` configures the Worker to serve static assets from `./dist`; do not set a Pages output directory or replace the `assets.directory` setting.
2. Ensure `SUPABASE_URL` (your project's HTTPS URL) and `SUPABASE_ANON_KEY` (the public anon/publishable key) are configured as **build environment variables** for the Worker. Never use a service-role key in a browser build. If preview builds are enabled, configure these variables for those builds too; otherwise they will intentionally fail rather than ship an unconfigured app.
3. Deploy `main` and verify client sign-in and database connectivity at the Worker’s existing `bot.scalpinea.com` domain. Keep its current custom domain and routes attached to the Worker.

The Supabase anon key is included in the static page and is public by design; access control must remain in the database policies and RPCs. The client page calls Supabase and public market-data APIs directly from the user's browser. Twelve Data forex requests for simulation go through the `simulation-market-worker` Edge Function so its API key is never included in the web app or APK.

## Cloudflare Worker admin web app

The Admin app can be hosted independently at `admin.scalpinea.com` using a separate Cloudflare Worker named **scalpin-admin**. The build script at `.github/scripts/build-cloudflare-admin.mjs` creates a web-only installable PWA bundle in `cloudflare-admin/dist`, then injects the configured Supabase URL and public anon key. The separate `cloudflare-admin/wrangler.jsonc` serves that directory, so this deployment does not replace the root `wrangler.jsonc` or the `scalperai` client Worker’s `dist` assets; the existing Android app build continues to use the unmodified Admin page.

1. In Cloudflare **Workers & Pages**, create a Worker connected to this repository. Set the production branch to `main`, framework preset to **None**, root directory to `cloudflare-admin`, build command to `node ../.github/scripts/build-cloudflare-admin.mjs`, and deploy command to `npx wrangler deploy`. The Worker name must be `scalpin-admin`, matching `cloudflare-admin/wrangler.jsonc`.
2. Configure build environment variables `SUPABASE_URL` and `SUPABASE_ANON_KEY` for the same Supabase project used by the Admin app. The anon key is public; never use a service-role key or provider secret in this browser build. The build fails if either value is missing or invalid.
3. Before exposing the app on its custom domain, create a Cloudflare Access application for `admin.scalpinea.com` with an allow policy limited to your email. `workers_dev` is disabled in the Admin Worker config so it has no public `workers.dev` bypass. Keep Supabase Auth and database RLS enabled as a second authorization layer.
4. Add `admin.scalpinea.com` as the Worker’s custom domain in Cloudflare. Keep it separate from the `scalperai` Worker and `bot.scalpinea.com`.
5. Verify that your Supabase user can sign in and that an authenticated user not listed in the `admins` table is denied.

The Admin web app can be installed from supported browsers. Chrome and Edge generally show an install prompt or an install option in the browser menu; on iPhone and iPad, open the site in Safari and choose **Share → Add to Home Screen**. The Admin service worker caches only the app shell and static icons for offline launch; it never caches Supabase requests or Admin data, so sign-in and live data still require an internet connection.

### Shared market data for personal simulation testing

The client simulation uses [Twelve Data real-time quotes](https://twelvedata.com/pricing) for seven USD currency pairs and derives EURJPY, GBPJPY, and EURGBP from those prices. Forex and optional silver quotes share one RLS-protected Supabase cache; they refresh every 15 minutes (96 snapshots/day, about 672 of the Basic plan's 800 daily credits), reserving 128 credits for retries or other API use. Each refresh uses seven one-credit requests—within the 8-credit/minute limit. Binance crypto and the PAXG gold proxy share a separate database cache that refreshes every 20 seconds. All allowlisted test accounts and devices read these shared snapshots, and database leases ensure only one Edge Function instance fetches each source at a time. The free Twelve Data plan is for personal/internal testing only; do not enable this data feed for other app users unless the provider plan and data license allow it.

1. Create a Twelve Data Basic account and API key for personal/internal testing.
2. In the Supabase project dashboard, add Edge Function secrets `TWELVE_DATA_API_KEY` and `TWELVE_DATA_TEST_ACCOUNT_NOS`. Set the latter to a comma-separated allowlist of your Scalpin client account numbers (for example, `123456,234567`); the worker only serves those accounts. Do not paste either value into chat, HTML, Android build variables, or source control.
3. Run the latest `setup.sql` in the Supabase SQL Editor. It creates the shared forex and crypto quote-cache rows and service-role-only RPC used to claim, publish, and share snapshots.
4. From the repository root, link the Supabase CLI to the project if needed (`npx supabase link --project-ref <project-ref>`), then deploy the function: `npx supabase functions deploy simulation-market-worker`.
5. Build/redeploy the client app. The function checks the existing client session and only serves prices when that account is in demo or simulation mode. The Supabase service-role key is used only inside the Edge Function, never in the client app.

If the function or SQL changes are unavailable, the client retains cached quotes and uses its existing direct market feeds as a fallback. If the Twelve Data secret is missing, forex stays on the exchange-rate fallback while crypto still uses the shared cache. Once deployed and configured, allowlisted simulation accounts read shared database snapshots instead of independently fetching forex, crypto, or metal prices.

The client uses the same Supabase RPCs in the website and APK. Run the latest `setup.sql` in the Supabase SQL Editor before signing in; it is safe to re-run and adds the database functions and lease used for shared simulation. Live state is polled every two seconds in the website; earlier APK builds poll every four seconds. In demo/simulation mode, one open client holds a short renewable writer lease and publishes the simulation; other clients read the shared state. A compatibility RPC lets earlier APK builds participate in the same lease. Rebuild the APK and redeploy Pages after client updates for the latest behavior.

The Android launcher names are **SCALPIN ADMIN** and **SCALPIN EA**. Both apps use the supplied square logo in `assets/icon-only.png` for their launcher and in-app logos, with `assets/icon-foreground.png` scaled for a fuller adaptive launcher appearance and `assets/icon-background.svg` as the background layer. The supplied portrait artwork is retained as `assets/splash-screen.png` and prepared as the 2732×2732 native splash image in `assets/splash.png`. Android launch screens use a solid blue background; Android 12+ also displays the centered logo from `assets/android-splash-icon.png`. The full splash artwork is not used as the activity window background, so it cannot bleed into native input pickers or dialogs after startup. Google Fonts load asynchronously so an unavailable or slow font request does not block the first app render. The web pages no longer add a second timed splash, so there is no extra two-second delay after the native launch screen.

The **Scalpin Android Play Release** Codemagic workflow builds upload-key-signed AABs and release APKs for both apps using the `scalpin-play-upload` Android signing reference. Attach a `scalpin-play-release` environment group containing `ANDROID_VERSION_CODE` and `ANDROID_VERSION_NAME`. If neither app has ever been uploaded to Play Console, start with version code `1`; otherwise choose a code higher than the latest code used by either listing. Increase the code for each later Play upload. Upload the AABs to Play Console; Google Play App Signing signs the APKs delivered to testers and users. The `scalpin-admin-upload-signed-release.apk` and `scalpin-client-upload-signed-release.apk` artifacts are signed with your upload key and can be installed directly, but Android may still require allowing installs from the app used to open them and may show a Play Protect warning. Signing does not bypass Android's sideloading protections.

## Admin-managed account and website settings

The latest `setup.sql` also adds per-account display overrides, shared broker/platform options, public website payment settings, and the per-account access-code reset RPC. Run it in Supabase before deploying these app updates. In the authenticated admin app, the selected client's **Client display overrides** affect only the labeled balance and win-rate display; broker-reported/live data, trade history, and simulation records remain unchanged. Blank override fields use the mode's stored value. Editing an account number or server requires matching credentials in the client and MT5 EA. Resetting a code affects only that account and revokes its client sessions, so that client must sign in again.

Existing installed APKs keep their current UI until rebuilt and installed; rebuild the Android apps after deploying the updated client and admin entrypoints.

The **Admin settings** tab manages the global broker/platform lists, website price, contact links, crypto wallet addresses/networks, and manual payment methods. The main website source is in the separate `scalpin-site` repository; its Workers build reads the public `app_config` row from the same Supabase project. Configure its Cloudflare build command as `node .github/scripts/build-cloudflare-site.mjs` and deploy command as `npx wrangler deploy`, with `SUPABASE_URL` and `SUPABASE_ANON_KEY` as build environment variables. Use only the public anon/publishable key; never put the service-role key in either app. See the `scalpin-site` README for the full setup.

## Supabase demo and simulation modes

Before using either mode, run the updated `setup.sql` in the Supabase SQL Editor. The simulator runs in the client app while it is open and connected; it is not a continuous server-side simulator. It does not place broker orders and uses available market quotes with simulated quotes as fallback. Simulated positions, balances, and trades are stored only in `demo_state`, `demo_positions`, and `demo_trades`, never in the live account, `positions`, or `trades` data. The apps use small status dots: amber for simulated mode, green for live, and gray for offline or unknown. They do not show mode banners or visible demo/simulation status labels.

**Demo mode** can be enabled from an account in the admin app with **Enable demo mode**. While enabled, EA polling is held stopped and live EA reports are ignored. Confirm any broker positions are closed before switching modes.

**Live-mode simulation placeholder** is available for a live-mode account in the admin app under **Live-mode simulation**. Enabling it sets the live EA run flag off, sends `close_all`, and blocks future EA polling/reports while simulation is active. The admin checks Supabase's reported live positions before enabling. Verify the broker account is flat yourself: an offline EA cannot receive the close command, and unreported broker positions cannot be checked by Supabase. Open and connect the client app to generate and sync placeholder activity. Stop the placeholder from the same admin control; its history remains in the separate demo tables. Stopping closes any simulated positions and retains them in simulation history.

Pushes and pull requests build debug APKs for testing. A manual workflow run can instead select `play-release` to create a signed Android App Bundle (AAB) for Google Play. Before selecting that option, create a GitHub Actions environment named `play-release`, restrict it to the `main` branch, and add these environment secrets:

- `ANDROID_UPLOAD_KEYSTORE_BASE64`
- `ANDROID_UPLOAD_STORE_PASSWORD`
- `ANDROID_UPLOAD_KEY_ALIAS`
- `ANDROID_UPLOAD_KEY_PASSWORD`

On Windows, create the Base64 secret with `[Convert]::ToBase64String([IO.File]::ReadAllBytes('<path-to-keystore>'))` in PowerShell, then add the output directly to GitHub Actions secrets. Do not paste it into chat or commit it.

Also configure `SUPABASE_URL` and `SUPABASE_ANON_KEY` as before. The new upload keystore and its locally stored secret values are in your session files folder; use the keystore's Base64 value for `ANDROID_UPLOAD_KEYSTORE_BASE64` and the matching values for the other three secrets. Keep the keystore outside the repository and back it up securely. The workflow assigns an increasing version code from its run number and verifies the generated Capacitor 9 Android minimum is API 26. Google Play App Signing should be enabled when setting up each app in Play Console; Play then signs the APKs delivered to users. Use the Play internal-testing track to test release builds rather than sharing a debug APK as a store release.

## MetaTrader 5 read-only mirror

The source is [mt5/ScalpinMirror.mq5](mt5/ScalpinMirror.mq5). It only calls the existing `client_login` and `client_state` RPCs. `client_state` returns live data or the account's stored demo/simulation state according to the mode set in the app; the mirror does not create simulated data, submit reports, or send trading commands. No app or database schema change is needed when these RPCs are already deployed.

1. In MT5, choose **File > Open Data Folder**. Copy `mt5/ScalpinMirror.mq5` into `MQL5\Experts\ScalpinMirror\`.
2. Press **F4** to open MetaEditor, open the copied file, and compile it with **F7**.
3. In MT5, open **Tools > Options > Expert Advisors**, enable **Allow WebRequest for listed URL**, and add your Supabase project URL (for example, `https://your-project.supabase.co`).
4. Open a chart, find **ScalpinMirror** in the Navigator under **Expert Advisors**, and attach it. Set `SB_URL`, `SB_KEY`, `AccountNo`, `ServerName`, and `AccessCode` in its Inputs.

Use the public anon/publishable Supabase key only; never use a service-role key. Enter the same account number, server, and access code used by the Scalpin client. The app must remain open and connected to produce ongoing demo/simulation updates; the mirror displays only the state the database currently returns. The first login creates a read session, but the mirror does not write account, position, or trade data. If MetaTrader reports WebRequest error 4014, recheck the allowed URL.

## MetaTrader 5 DB position copier

The separate copier source is [mt5/ScalpinExecutor.mq5](mt5/ScalpinExecutor.mq5). It logs in with the Scalpin account credentials, reads `client_state`, and reconciles the returned positions with positions on the attached MT5 account. Unlike the mirror, **this EA places and closes MT5 trades**. It does not modify the Scalpin app or report its MT5 trades back to the database.

Install and compile it using the same MT5 Data Folder and MetaEditor steps above. In MT5, enable **Allow Algo Trading** and **Allow WebRequest for listed URL**, add the Supabase project URL, then set the copier's `SB_URL`, public anon/publishable `SB_KEY`, `AccountNo`, `ServerName`, and `AccessCode`. It requires an MT5 hedging account. Keep `DemoOnly=true`; by default it refuses to initialize on a real account. The existing lot cap, max-open limit, signal-age check, emergency stop option, and daily-loss halt remain in place. `TestMode` generates fake signals that can open demo trades; keep it off for DB copying.

The copier continues to depend on the app's Supabase `client_state` RPC; it does not generate an independent strategy. Copying Scalpin demo/simulation positions is disabled by default. To test those positions on an MT5 demo account, set `CopySimulationToDemo=true` in the EA Inputs. This option independently refuses to run on a real MT5 account, even if `DemoOnly` is turned off. The source engine must also be running and report positions. The database and app remain unchanged.

## Trade detail views
- Admin monitor: [admin-trades.html](admin-trades.html) — administrator sign-in, client filtering, open positions, and closed trade history.
- Client monitor: [client-trades.html](client-trades.html) — client sign-in, open positions, and reported closed trades.

These are standalone pages alongside the `admin-index.html` and `client-index.html` entrypoints. They are not currently included in the Android APK build. Live mode requires the configured Supabase project and authenticated access. Only fields returned by the database/API can be displayed; exit price and other unreported trade properties are not available in the current client-state RPC.

The upload key itself is free to create. Google Play Console registration has a one-time US$25 fee (regional payment rules may apply). Run the **Build Android apps** workflow from the Actions tab. The generated key's certificate is saved separately in the session files folder; it is public information and can be used to verify or register the upload certificate if Play Console requests it.
