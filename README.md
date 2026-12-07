# Scalpin (flat app layout)
HTML entrypoints and Capacitor configuration live in the repo root; the npm manifests and lockfiles are separated into `admin/` and `client/`. See [ARCHITECTURE.md](ARCHITECTURE.md) for the Mermaid runtime map and [architecture.dsl](architecture.dsl) for the Structurizr C4 model.

The GitHub Actions workflow at `.github/workflows/android.yml` assembles the admin and client apps from their root-level HTML entrypoints. Their Capacitor 9 manifests and lockfiles are kept separately in `admin/` and `client/`; builds use Node 24, JDK 21, and `npm ci` to install the locked dependency versions. Capacitor 9 requires Android 8.0/API 26 or newer, so Android 10+ devices are above the app's minimum OS level.

The root-level `codemagic.yaml` defines the **Scalpin Android APKs** workflow. It builds debug APKs for both apps and uses the same Supabase placeholder injection as GitHub Actions. In Codemagic, create an environment variable group named `scalpin-supabase` with `SUPABASE_URL` (an `https://` project URL) and `SUPABASE_ANON_KEY` (the public anon/publishable key), then add that group to the application. Do not use a Supabase service-role key in a client build. The artifacts are named `scalpin-admin-debug.apk` and `scalpin-client-debug.apk`.

Both Android workflows generate launcher icons for each app with Capacitor Assets from the shared 1024×1024 `assets/icon-only.png` source.

The **Scalpin Android Play Release** Codemagic workflow builds upload-key-signed AABs and release APKs for both apps using the `scalpin-play-upload` Android signing reference. Attach a `scalpin-play-release` environment group containing `ANDROID_VERSION_CODE` and `ANDROID_VERSION_NAME`. If neither app has ever been uploaded to Play Console, start with version code `1`; otherwise choose a code higher than the latest code used by either listing. Increase the code for each later Play upload. Upload the AABs to Play Console; Google Play App Signing signs the APKs delivered to testers and users. The `scalpin-admin-upload-signed-release.apk` and `scalpin-client-upload-signed-release.apk` artifacts are signed with your upload key and can be installed directly, but Android may still require allowing installs from the app used to open them and may show a Play Protect warning. Signing does not bypass Android's sideloading protections.

## Supabase demo mode

Before using demo mode, run the updated `setup.sql` in the Supabase SQL Editor. In the admin app, open a client account and enable **Demo mode** to start its simulated engine; the client app must be open and connected for simulated positions and trades to be generated and synced. Both apps show an orange **DEMO MODE** indicator. Switching back to live mode stops the simulator and retains its records in the separate demo tables; demo positions and trades are never written to the live tables.

The demo engine does not place broker orders. It simulates account activity in the client app using available market quotes (with simulated quotes as fallback). While demo mode is enabled, EA polling is held stopped and live EA reports are ignored. Verify any existing broker positions are closed before changing a client to demo mode.

Pushes and pull requests build debug APKs for testing. A manual workflow run can instead select `play-release` to create a signed Android App Bundle (AAB) for Google Play. Before selecting that option, create a GitHub Actions environment named `play-release`, restrict it to the `main` branch, and add these environment secrets:

- `ANDROID_UPLOAD_KEYSTORE_BASE64`
- `ANDROID_UPLOAD_STORE_PASSWORD`
- `ANDROID_UPLOAD_KEY_ALIAS`
- `ANDROID_UPLOAD_KEY_PASSWORD`

On Windows, create the Base64 secret with `[Convert]::ToBase64String([IO.File]::ReadAllBytes('<path-to-keystore>'))` in PowerShell, then add the output directly to GitHub Actions secrets. Do not paste it into chat or commit it.

Also configure `SUPABASE_URL` and `SUPABASE_ANON_KEY` as before. The new upload keystore and its locally stored secret values are in your session files folder; use the keystore's Base64 value for `ANDROID_UPLOAD_KEYSTORE_BASE64` and the matching values for the other three secrets. Keep the keystore outside the repository and back it up securely. The workflow assigns an increasing version code from its run number and verifies the generated Capacitor 9 Android minimum is API 26. Google Play App Signing should be enabled when setting up each app in Play Console; Play then signs the APKs delivered to users. Use the Play internal-testing track to test release builds rather than sharing a debug APK as a store release.

## Trade detail views
- Admin monitor: [admin-trades.html](admin-trades.html) — administrator sign-in, client filtering, open positions, and closed trade history.
- Client monitor: [client-trades.html](client-trades.html) — client sign-in, open positions, and reported closed trades.

These are standalone pages alongside the `admin-index.html` and `client-index.html` entrypoints. They are not currently included in the Android APK build. Live mode requires the configured Supabase project and authenticated access. Only fields returned by the database/API can be displayed; exit price and other unreported trade properties are not available in the current client-state RPC.

The upload key itself is free to create. Google Play Console registration has a one-time US$25 fee (regional payment rules may apply). Run the **Build Android apps** workflow from the Actions tab. The generated key's certificate is saved separately in the session files folder; it is public information and can be used to verify or register the upload certificate if Play Console requests it.
