# Cashew Custom Web App — Technical Documentation

**Repository:** `tomna1993/Cashew` (fork of `jameskokoska/Cashew`, GPL-3.0)  
**Documentation language:** English (strictly Cashew-related technical details only)  
**Branch strategy:** `main` (stable production) · `doc` (documentation) · `dev` (unified Worker + D1 sync, QR pairing, Google removal & future UI simplification)

---

## 1. Goals & Architecture Decisions

This fork adapts Cashew for lightweight, zero-cost, cross-platform personal use (**Android, iOS, and Desktop**) as a **Web App (PWA)** with minimal maintenance, **no Google dependency**, **zero CLI setup for new deployments**, and **no vendor lock-in**.

### Key Architectural Decisions

| Area | Decision | Rationale |
|---|---|---|
| **iOS & cross-platform distribution** | **Web App (PWA)** (`Add to Home Screen`) | Free Apple ID Xcode sideloading expires every **7 days**; Apple Developer Program costs **$99/year**. A Safari Home Screen PWA costs **$0** and never expires. |
| **Web hosting + sync backend** | **Unified Cloudflare Worker** (Static Assets + Sync API + D1) | **$0**, no credit card required, unlimited static bandwidth, **500 builds/month**, supports private repos, provides isolated preview URLs per branch (avoiding IndexedDB collisions), and removes the need for a separate API deployment. |
| **Authentication & Google removal** | **Google Sign-In / Drive removed**; replaced by self-hosted `Bearer` token + **QR pairing** + manual backup export/import | Google web OAuth tokens expire after ~1 hour and require Google Cloud Console setup (`origin_mismatch`, `People API`). A long-lived token + QR pairing works permanently with zero accounts or emails. |
| **First-run provisioning** | **Browser First-Run Setup Modal** (`/sync/status` + one-time `/sync/setup`) | Eliminates running `schema.sql` or `wrangler secret put` locally for fresh deployments. Stores only the **SHA-256 hash** of the generated token and locks permanently after activation. |
| **Why not GitHub Pages?** | Replaced by Cloudflare | Free GitHub Pages requires a public repo and offers no native separate-domain branch previews. Cashew uses a fixed IndexedDB database name (`db`), so `main` and `dev` on the same origin would collide. |
| **Why not raw GCP / Firebase Hosting / Vercel?** | Cloudflare selected | Raw GCP requires a billing account; Firebase Hosting Spark has a hard **360 MB/day** egress stop; Vercel Hobby has a 100 GB/month cap and strict non-commercial terms. |
| **Why Cloudflare D1 instead of R2?** | **Cloudflare D1** | D1 free tier (5 GB storage, 5M row reads/day, 100k row writes/day) requires **no credit card**. Activating R2 requires a payment method. |
| **Why a REST blob API instead of WebDAV?** | `GET/PUT/DELETE /sync` + `Bearer` token | Most hosted WebDAV providers lack browser **CORS** headers needed by PWAs. A tiny REST contract works identically on Cloudflare D1 and on any Node/Docker/VPS host. |
| **Why not host one shared public multi-user server?** | Self-hosted per household/user | Shared hosting hits D1 free storage/write limits quickly and creates privacy, GDPR, and abuse liability. Self-hosting stays $0 per user, fully isolated, and GDPR-minimal. |
| **Why not deploy `vfyuj/cashew-selfhosted` directly?** | Kept this fork; adopted key learnings | `cashew-selfhosted` is strictly online-only (no offline edits) and requires an always-on Docker server. We kept Cashew's local IndexedDB storage while adopting its CanvasKit flags and minimal backup-API design. |

### Data Durability & Recovery Model
- `SYNC_TOKEN` is **only an API access key**, **not** an encryption key — losing it never destroys data.
- Full SQLite copies live locally in every paired device's IndexedDB **and** remotely in Cloudflare D1 (`sync_files` + `sync_chunks`).
- If a token or pairing link is ever lost, rotate it via `npx wrangler secret put SYNC_TOKEN` in Cloudflare with zero data loss (or export directly with `wrangler d1 export`).
- Because sync mirrors deletions, the recommended habit is saving **Server URL + Sync Token** (or the pairing link) in a password manager and periodically exporting a manual `.sql`/`.sqlite` backup (`Sync & Backup → Export Data File`).

### Target UI Scope (next phase on a feature branch)
Keep Cashew's battle-tested engine (categories, subcategories, budgets, accounts, transfers, search, CSV export) while simplifying the UI around 5 core workflows:
1. Add expense, income, and transfer transactions
2. Edit expense, income, and transfer transactions
3. View budgets and accounts
4. Search transactions
5. Manage recurring transactions (add, edit, delete)

---

## 2. Hosting Comparison

| Feature | Cloudflare *(Workers / Pages)* | Firebase Hosting *(Spark)* | Vercel *(Hobby)* | GitHub Pages *(Free)* | Raw GCP *(Run/Storage)* |
|---|---|---|---|---|---|
| Cost / credit card | $0, **no card** | $0, no card | $0, no card | $0, no card | Billing card required |
| Private GitHub repo | **Yes** | Yes (via CLI/Actions) | Yes | **No** (Pro required) | Yes |
| Separate-domain `dev` preview | **Yes (native)** | Yes (preview channels) | Yes (native) | **No** (shared origin) | Manual setup |
| Bandwidth / build limits | Unlimited static, 500 builds/mo | 360 MB/day (hard stop) | 100 GB/mo | 100 GB/mo (soft) | Usage-based |
| Commercial use | Allowed | Allowed | Personal only | Non-commercial | Allowed |

> **Note on private repos:** GitHub does not allow converting a fork of a public repository to private directly. If a private repository is needed later, create an empty private repo, run `git clone --depth 1 <fork-url>`, switch `origin` via `git remote set-url`, and push `main`.

---

## 3. Flutter Version & Build Parameters

The Flutter application lives inside the **`budget/`** subdirectory (not the repository root).

### Flutter Version Resolution History

| Flutter Version | Outcome | Cause |
|---|---|---|
| Latest `stable` | Failed (`pub get`) | `flutter_localizations` / `easy_localization` required `intl ^0.20.3`, conflicting with `budget/pubspec.yaml` (`intl: ^0.18.1`). |
| `3.16.9` (Dart `3.2.6`) | Failed (`pub get`) | `image_picker >=1.1.0` requires Dart SDK `>=3.3.0 <4.0.0`. |
| **`3.19.6`** (Dart `3.3.x` + `intl 0.18.1`) | **Succeeded** | Matches all constraints in `budget/pubspec.yaml`, including `qr_flutter: ^4.1.0` (which resolves transitive `qr: 3.0.1` — note `qr 3.0.2` requires Dart `>=3.4.0`). |

### Final Cloudflare Build Command
```bash
git clone https://github.com/flutter/flutter.git -b 3.19.6 --depth 1 /tmp/flutter \
  && /tmp/flutter/bin/flutter config --enable-web --no-analytics \
  && cd budget \
  && /tmp/flutter/bin/flutter pub get \
  && /tmp/flutter/bin/flutter build web --release --base-href "/" --web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/
```

**Why these flags matter:**
- `--base-href "/"`: Cloudflare serves the app at the root of the `*.workers.dev` origin (unlike GitHub Pages project URLs, which required `"/Cashew/"`).
- `--web-renderer canvaskit`: Prevents Flutter `3.19`'s default `auto` mode from falling back to the legacy HTML renderer on phones.
- `--dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/`: Serves CanvasKit from the local `build/web/canvaskit/` copy instead of downloading several MB from `www.gstatic.com` on every launch.

---

## 4. Historical Reference: Phase 1 (GitHub Pages & Google Cloud OAuth)

This fork originally deployed to GitHub Pages via GitHub Actions (`.github/workflows/deploy-pages.yml`, later deleted) and used Cashew's built-in Google Drive `appDataFolder` sync. **Google Sign-In and Google Drive sync have been completely removed on `dev`**; this section is retained only as historical context:

- Required enabling both **Google Drive API** (`drive.googleapis.com`) and **People API** (`people.googleapis.com`) — omitting People API caused HTTP `403 SERVICE_DISABLED`.
- Required an `External` OAuth Consent Screen in Testing mode with household test users and a `Web application` Client ID placed in `budget/web/index.html` (`google-signin-client_id`, now removed on `dev`).
- Did **not** use Firebase Auth; `iframe.js:322` unauthorized-domain warnings were harmless for Drive sync.
- **Why it was removed:**
  1. `google_sign_in_web` silent sign-in no longer refreshes Drive scopes (`accountAndBackup.dart`), forcing manual re-login roughly every hour.
  2. Every new origin (e.g., preview URLs) triggered `Error 400: origin_mismatch`, and adding preview URLs risked overwriting production Drive data.
  3. Flutter `3.19`'s default `onlineFirst` Service Worker failed offline on iOS Safari PWA (`FetchEvent.respondWith received an error: TypeError: Load failed` / black screen).
  4. Users can export manual backups directly and optionally use self-hosted sync without any Google account.

---

## 5. Learnings from `vfyuj/cashew-selfhosted`

Reviewing [`vfyuj/cashew-selfhosted`](https://github.com/vfyuj/cashew-selfhosted) surfaced four insights:
1. Self-hosting CanvasKit (`FLUTTER_WEB_CANVASKIT_URL=/canvaskit/`) removes the blocking `gstatic.com` fetch on every load.
2. Forcing `--web-renderer canvaskit` eliminates Flutter `3.19`'s mobile HTML renderer bugs on iOS Safari.
3. Even `cashew-selfhosted` drops offline editing (strictly online-only server ledger) and requires an always-on Docker host.
4. Keeping file sync down to simple `LIST / GET / PUT / DELETE` endpoints keeps the server trivial and portable.

*(Note: `cashew-selfhosted` upgraded to Flutter `3.44.0`, noting a fix for iOS 26 Safari password autofill.)*

---

## 6. Unified Cloudflare Workers + D1 Deployment (`dev` Branch)

This fork uses Cloudflare's **Workers Builds** pipeline rather than legacy Cloudflare Pages, building directly inside Cloudflare (**0 GitHub Actions minutes**). One Worker serves both the Flutter web app and the `/sync` API backed by D1.

### Root `wrangler.jsonc`
```jsonc
{
  "name": "cashew-tomna",
  "main": "./sync-server/cloudflare-worker/src/index.js",
  "compatibility_date": "2026-12-01",
  "assets": {
    "directory": "./budget/build/web",
    "not_found_handling": "single-page-application",
    "binding": "ASSETS",
    "run_worker_first": ["/health", "/sync", "/sync/*"]
  },
  "d1_databases": [
    {
      "binding": "DB",
      "database_name": "cashew-sync-db"
    }
  ],
  "previews": {},
  "workers_dev": true,
  "preview_urls": true
}
```

### Cloudflare Workers Preview Gotchas (Solved by `scripts/wrangler-with-d1.mjs`)
Two real-world Cloudflare Workers Preview behaviors were discovered and solved cleanly without committing any personal `database_id` values to Git:
1. **No binding inheritance:** `npx wrangler preview` does **not** inherit top-level `d1_databases` bindings when `"previews": {}` is empty (resulting in `dbConfigured: false` at runtime).
2. **Explicit `database_id` required in preview beta:** Unlike `wrangler deploy` and the *Deploy to Cloudflare* button (which auto-provision D1 when `database_id` is omitted), `wrangler preview` *(open beta)* fails with API error **`code: 10021`** (`binding DB of type d1 must have a database_id specified`).

**Solution — `scripts/wrangler-with-d1.mjs` (zero dependencies, pure ESM):**
- Usage: `node scripts/wrangler-with-d1.mjs preview` or `node scripts/wrangler-with-d1.mjs deploy`.
- Targets `cashew-sync-db-dev` for `preview` (strictly isolated from prod!) and `cashew-sync-db` for `deploy`.
- Checks optional env overrides (`D1_PREVIEW_DATABASE_ID`, `D1_DATABASE_ID`, `D1_PREVIEW_DATABASE_NAME`, `D1_DATABASE_NAME`).
- Otherwise runs `npx wrangler d1 list --json` to locate the database UUID; if missing, runs `npx wrangler d1 create <name>` automatically.
- Writes a temporary config in `os.tmpdir()` with absolute `main` and `assets.directory` paths plus the resolved `database_id`, executes `npx wrangler <preview|deploy> --config <tmp>`, and deletes the temp file in `finally`.

### Cloudflare Dashboard Settings
| Setting | Value |
|---|---|
| **Production branch** | `main` |
| **Framework preset** | `None` |
| **Path / Root directory** | `/` |
| **Build command** | See Section 3 (`flutter build web --release --base-href "/" --web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/`) |
| **Deploy command** | `node scripts/wrangler-with-d1.mjs deploy` *(or `npx wrangler deploy` on fresh auto-provisioned deploys)* |
| **Preview command** | `node scripts/wrangler-with-d1.mjs preview` |
| **Enable Preview builds** | Enabled (`true`) |
| **Protect with Cloudflare Access** | Disabled (`false`) for PWA usability |
| **Optional Build watch paths** | `budget/**` (note: also watch `sync-server/**`, `scripts/**`, `wrangler.jsonc` if changed) |

> **Dashboard note:** Until `dev` (which adds `"main"` to `wrangler.jsonc`) is merged into `main`, the production Worker's **Bindings** tab shows *"Bindings cannot be added to a Worker that only has static assets"*.

### Safe `dev` Branch Isolation
Because Cashew stores its web SQLite database in IndexedDB under the fixed name **`db`** (`budget/lib/database/platform/web.dart`):
- **Never** host `dev` under a sub-path of the production origin (e.g., `/dev/`).
- **Always** test `dev` on its separate preview origin (`*.workers.dev`), backed by the separate `cashew-sync-db-dev` D1 database.

---

## 7. Portable Custom Sync API, First-Run Setup & QR Pairing (`dev` Branch)

Cashew's native sync (`budget/lib/struct/syncClient.dart`) exchanges per-device SQLite snapshot files named `sync-<clientID>.sqlite`. Replacing Google Drive only requires a tiny file-sync adapter — preserving table merging, conflict resolution, delete logs, and local IndexedDB storage.

### REST API Contract (`sync-server/`)
Both **`sync-server/cloudflare-worker/src/index.js`** and **`sync-server/portable-node/server.js`** implement the exact same contract:

| Route | Auth | Purpose |
|---|---|---|
| `GET /health` | None | Health check (`{"status":"ok","backend":"..."}`) |
| `GET /sync/status` | None | Returns `{"initialized":bool,"dbConfigured":bool,"setupAvailable":bool,"backend":"..."}` |
| `POST /sync/setup` | None *(one-time)* | Accepts `{"token":"<16-256 chars>"}` only when uninitialized and DB is empty; stores SHA-256 hash and locks permanently (`201`, then `409`) |
| `GET /sync` | `Bearer` | List files (`[{name, modifiedTime, size}]`) |
| `GET /sync/:name` | `Bearer` | Download raw `.sqlite` bytes (`application/octet-stream`) |
| `PUT /sync/:name` | `Bearer` | Atomic upload/replace (max `20 MB`) |
| `DELETE /sync/:name` | `Bearer` | Delete file and its chunks |

**Security & correctness details:**
- **Auth:** `Authorization: Bearer <token>` verified via SHA-256 constant-time byte comparison. Raw tokens are never stored in D1 or `data/.sync-config.json` (only the 64-char hex SHA-256 hash).
- **Pre-lock override:** Setting a `SYNC_TOKEN` secret/env var locks the server immediately and disables `POST /sync/setup` (`409`).
- **Pre-populated DB safety guard:** If `sync_files` already contains files (or `./data` already contains `sync-*.sqlite`) and neither `SYNC_TOKEN` nor a stored hash exists, `/sync/setup` fails closed (`setupAvailable: false`, `409`).
- **CORS:** `Access-Control-Allow-Origin: *`, `GET, POST, PUT, DELETE, OPTIONS`, `Authorization, Content-Type`.
- **Filename validation:** `/^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/` (blocks `..`, `/`, and `\`). Spaces and commas are permitted because Cashew's `getDeviceInfo()` (`budget/lib/functions.dart:1107`) generates values like `Macintosh intel m` and `iPhone15,4`.
- **D1 auto-schema & chunking:** On first request, `ensureSchema(env.DB)` creates `sync_config`, `sync_files`, and `sync_chunks` automatically (`CREATE TABLE IF NOT EXISTS`). Files are split into **512 KB binary chunks** (under D1's **2 MB** row/BLOB cap) and committed atomically via `env.DB.batch()`.
- **Static asset fallback:** Non-API paths call `env.ASSETS.fetch(request)` when bound (unified mode), or return `404` when running standalone.

### D1 Schema (`sync-server/cloudflare-worker/schema.sql`)
```sql
CREATE TABLE IF NOT EXISTS sync_config (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_files (
  name TEXT PRIMARY KEY,
  modified_time TEXT NOT NULL,
  size INTEGER NOT NULL,
  chunk_count INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS sync_chunks (
  name TEXT NOT NULL,
  idx INTEGER NOT NULL,
  data BLOB NOT NULL,
  PRIMARY KEY (name, idx),
  FOREIGN KEY (name) REFERENCES sync_files(name) ON DELETE CASCADE
);
```

### Zero-CLI First-Run Browser Setup
1. Opening a freshly deployed app triggers `GET /sync/status` (same-origin).
2. On plain static hosts (404 / non-JSON) or already-initialized servers (`setupAvailable: false`), the check exits silently.
3. On an uninitialized Worker with a bound empty D1 database, Cashew opens **`Set Up Cloud Sync`**:
   - Displays the auto-detected `Server URL` (`window.location.origin`).
   - Generates a **192-bit random token** (`Random.secure()`, 32 URL-safe base64url characters) with regenerate and copy buttons plus **`Copy All for Password Manager`**.
   - Requires checking *"I saved my Server URL and Sync Token"* before enabling **`Activate Sync`**.
   - Calls `POST /sync/setup` to lock the server permanently, saves credentials locally, and immediately advances to **`Sync Activated!`** displaying the QR code and `#sync=...` pairing link.

> **Security note for public URLs:** Between deploying a brand-new empty instance and opening it for the first time, whoever opens it first could claim `/sync/setup` (no data exists yet, and setting `SYNC_TOKEN` in Cloudflare Dashboard locks it preemptively if desired).

### QR Code & `#sync=<base64url>` Pairing (No Camera Permission Needed)
- **Payload:** `{"v":1,"u":"<normalizedServerUrl>","t":"<token>"}` encoded as unpadded base64url in the URL hash fragment: `https://<app-origin><path>#sync=<base64url>` (~176 bytes for a typical Workers URL + token).
- **Privacy:** Hash fragments (`#...`) are **never sent to the web server** or recorded in HTTP access logs.
- **Immediate cleanup:** `captureRemoteSyncPairingFromBrowserUrl()` runs in `main.dart` right after `initializeSettings()`, caches the parsed config in memory, and immediately strips `#sync=...` via `window.history.replaceState(...)`.
- **Rendering:** `qr_flutter: ^4.1.0` renders a high-contrast black-on-white QR code (`size: 232`, ECC `M`, white quiet zone) via `QrImageView`.
- **Scanning:** Use the phone's **native Camera app** (no in-app camera scanner or permission prompt needed).
- **Onboarding & existing devices:** Prompts **`Connect Sync Server?`** with **`Connect & Sync`** both on `OnBoardingPage` (auto-completes onboarding and pulls existing data immediately) and on already-onboarded devices (warning if replacing an existing sync server).

### Migrating Off Cloudflare (Zero Lock-In)
`sync-server/portable-node/` provides a zero-dependency Node.js server + `Dockerfile` implementing the exact same routes (including `GET /sync/status` and atomic `POST /sync/setup` via `flag: "wx"` writing `data/.sync-config.json`):
```bash
cd sync-server/portable-node
docker build -t cashew-sync .
docker run -d --name cashew-sync -p 8080:8080 -e SYNC_TOKEN="same-token" -v $(pwd)/data:/data cashew-sync
```
Update only **Server URL** under *Sync & Backup → Server Settings* — zero app code changes required.

### Client & Infrastructure Files Changed on `dev`
| File | Change |
|---|---|
| `wrangler.jsonc` | Unified Worker config (`main`, `assets.binding: "ASSETS"`, `run_worker_first`, top-level `DB`, `"previews": {}`, `workers_dev`, `preview_urls`) |
| `scripts/wrangler-with-d1.mjs` *(new)* | Zero-dep ESM wrapper resolving/auto-creating D1 `database_id` for `preview` and `deploy` without committing IDs to Git |
| `sync-server/cloudflare-worker/src/index.js` | Auto-schema, `/sync/status`, atomic `/sync/setup`, SHA-256 hash auth, pre-populated DB guard, 512 KB chunking, `ASSETS` fallback |
| `sync-server/cloudflare-worker/schema.sql` | Added `sync_config` table (manual execution now optional) |
| `sync-server/portable-node/server.js` | Parity with Worker: `/sync/status`, atomic `/sync/setup` (`flag: "wx"`), optional `SYNC_TOKEN` |
| `budget/pubspec.yaml` | Added `qr_flutter: ^4.1.0` (resolves `qr: 3.0.1` on Dart `3.3.x`) |
| `budget/lib/struct/remoteSyncClient.dart` *(new)* | REST client, pairing encoder/decoder, URL fragment capture + `replaceState`, `generateSecureSyncToken()`, `checkSameOriginSetupAvailable()`, `initializeRemoteSyncServer()` |
| `budget/lib/widgets/remoteSyncPairing.dart` *(new)* | Shared `_PairingQrBox`, `showRemoteSyncPairingQrDialog()`, `maybePromptFirstRunSyncSetup()`, `maybePromptPendingRemoteSyncPairing()` |
| `budget/lib/main.dart` | Calls `captureRemoteSyncPairingFromBrowserUrl()`; removes `EnableSignInWithGoogleFlyIn()` |
| `budget/web/index.html` | Removes `google-signin-client_id` meta tag |
| `budget/lib/pages/onBoardingPage.dart` | Replaces Google Sign-In with `Let's go!` + local/backup note; invokes pairing / first-run setup modals |
| `budget/lib/pages/accountsPage.dart` | Clean `Sync & Backup` page (`Connect Sync Server`, `ExportDB`, `ImportDB`; connected card adds `Pair Device (QR)`); removes Google Drive UI & web info popup |
| `budget/lib/widgets/accountAndBackup.dart` | Changes `GoogleAccountLoginButton` to `Sync & Backup` / `Custom Sync`; disables `signInGoogle`, `signInAndSync`, and Drive reminder popup |
| `budget/lib/pages/settingsPage.dart` | Renames `google-drive` entry to `Sync & Backup` (keeps `ExportDB`, `ImportDB`, `ExportCSV`, `ImportCSV`) |
| `budget/lib/struct/defaultPreferences.dart` | Adds `remoteSyncUrl` and `remoteSyncToken` |
| `budget/lib/struct/syncClient.dart` | Custom-sync-only `createSyncBackup`, `runForceSignIn`, and `_syncData`; removes Google Drive branches |
| `budget/lib/widgets/navigationFramework.dart` | Removes Google/Drive/Gmail background calls from `runAllCloudFunctions()`; invokes pairing / first-run setup modals |
| `budget/lib/widgets/pullDownToRefreshSync.dart` | Enables pull-to-refresh only when `isCustomSyncConfigured()` |
| `budget/lib/widgets/navigationSidebar.dart` | Uses `isSyncLoggedIn()` |

*(Legacy `google_sign_in` / `firebase_*` packages remain in `budget/pubspec.yaml` temporarily to avoid Flutter `3.19.6` dependency churn; they are unreachable from the UI and startup flows.)*

---

## 8. Mobile PWA Installation & Offline Behavior

### Installing on iOS (Safari)
1. Open the deployed Cashew URL in **Safari** (not an in-app browser).
2. Tap **Share** (`□↑`) → **Add to Home Screen**.
3. Keep **Open as Web App** enabled (when shown) and tap **Add**.
4. Launch **Cashew** from the Home Screen for full-screen standalone mode.

### Installing on Android (Chrome)
1. Open the deployed Cashew URL in **Chrome**.
2. Tap the **Menu** button (`⋮`) → **Install app** (or **Add to Home screen**).
3. Confirm with **Install** and launch **Cashew** from the Home Screen or app drawer.

> **Storage isolation note:** On iOS Safari especially, a Home Screen PWA maintains separate IndexedDB/`localStorage` storage from regular Safari tabs. Pair the installed Home Screen app (via QR link or **Sync & Backup → Connect Sync Server**) if it was first opened in a normal tab.

### Local-First Offline Storage & Sync Timing
- **Offline writes:** Every transaction, edit, account, category, budget, and delete is written immediately to Drift SQLite inside the browser's **IndexedDB** (`db`). Data persists locally across tab closes and reloads even without internet.
- **Silent offline handling:** `syncEveryChange` defaults to `true` on web (`defaultPreferences.dart`). After a **5-second debounce** (`syncClient.dart`), `watchAllForAutoSync()` calls `createSyncBackup()`. When offline, custom sync upload errors are caught silently so edits stay saved locally without blocking popups.
- **When changes sync after reconnecting:** Currently, there is **no** `window.online` event listener in the web client. Pending local changes sync on:
  1. the **next edit** (after the 5-second debounce),
  2. **reopening / reloading** the app (`runAllCloudFunctions()`),
  3. **pull-to-refresh** (`PullDownToRefreshSync`), or
  4. tapping **`Sync Now`** (**Sync & Backup**) or the **sidebar sync button**.
- **iOS Safari cold offline launch caveat:** While an already-open PWA continues saving locally offline, Flutter `3.19`'s default `flutter_service_worker.js` `onlineFirst` handler can throw `FetchEvent.respondWith received an error: TypeError: Load failed` or render a black screen on a cold start with no network. Test cold offline launches explicitly on target iOS devices.

---

## 9. CSV Migration, Subcategories & UI Setup Reference

### CSV Import Format (Cashew 6-Column Template)
- **Header:** `Date,Amount,Category,Title,Note,Account`
- **Encoding / line endings:** UTF-8 (no BOM), CRLF (`\r\n`)
- **Date format:** `yyyy-MM-dd HH:mm:ss.SSS` (uppercase `MM`; unique `+1s` offset per same-day entry prevents duplicate drops and timezone day shifts)
- **Amounts:** Negative for expenses, positive for income/refunds; dot decimal separator; no thousands separators or non-breaking spaces (`\xa0`).

### Subcategory Import Behavior
- Cashew imports subcategories via the **`Category`** column:
  - If an existing subcategory matches the CSV value, the row is assigned directly to it under its parent category.
  - If not, Cashew creates it as a main category, which can be converted once via **Edit category → Convert Into Subcategory**.
- **Collision rule:** Category and subcategory names must be **globally unique (case-insensitive)** across different parent categories, otherwise Cashew merges them.
- **Multi-tag / cross-category labels:** Assign the primary structural breakdown as the subcategory and retain secondary or cross-cutting tags in `Note`.
- **Special categories:** Keep `Transfer` and `Reconciliation` excluded from budgets and spending summaries.

### UI Readability & Color Setup
- On Cashew's *Edit Transaction* screen, a mid-tone blue-grey category background clashes with Cashew's default accent color (upstream **Issue #206**), hiding the selected subcategory pill and income arrow.
- **Recommended theme settings:** `Theme Mode`: **Light**, `Accent Color`: **White**, `Material You`: **Off**.
- **Recommended category palette:** Very light pastel backgrounds (`>= 13:1` contrast vs dark text) for main categories; vibrant, distinct colors for sibling subcategories.

### Resetting & Avoiding Duplicate Imports
- Before re-importing CSV data, wipe local data (and remote sync files if connected):
  1. `More → Settings & Customization → About Cashew → Delete All Data`
  2. `Sync & Backup → Reset remote sync files` (if using self-hosted sync)
  3. (Or clear site data for the web origin in browser settings.)
- Set the default wallet currency (e.g., `EUR`) **before** importing so newly created wallets do not default to `USD`.
- Verify any test rows do not accidentally carry `repeat every 1 month` in the `extra` column when checking exports.

---

## 10. Verification Status & Production Rollout Checklist

### Verified on `dev` (`19f2725`)
- Cloudflare `dev` Flutter `3.19.6` web compilation with `qr_flutter: ^4.1.0` (`qr: 3.0.1`) and Google sync removed: **passed with 0 Dart errors** (`57.3s`).
- `node scripts/wrangler-with-d1.mjs preview`: **passed end-to-end on Cloudflare Workers Builds** (auto-created isolated `cashew-sync-db-dev` and deployed preview cleanly).
- Live `dev` end-to-end verification: First-Run `Set Up Cloud Sync` modal, QR code + `#sync=...` pairing, and Google-free UI **confirmed working**.
- In-memory mock D1 test for `sync-server/cloudflare-worker/src/index.js`: **passed** (`ASSETS` fallback, `/sync/status`, short token `400`, one-time setup `201`, repeat setup `409`, 1.2 MB 3-chunk round-trip with `number[]` BLOB emulation, pre-populated DB fail-closed `409`, `env.SYNC_TOKEN` override, missing `DB` `503`).
- `scripts/wrangler-with-d1.mjs` mock `npx` test: **passed** (env override, `d1 list` lookup, `d1 create` auto-provisioning, absolute temp-config paths, cleanup).
- `node --check` passed on `cloudflare-worker/src/index.js`, `portable-node/server.js`, and `scripts/wrangler-with-d1.mjs`. *(Live TCP test of `portable-node/server.js` was not run in the sandboxed environment.)*

### Production (`main`) Rollout Steps
1. Set Cloudflare Dashboard **Deploy command** to `node scripts/wrangler-with-d1.mjs deploy` (and keep **Preview command** as `node scripts/wrangler-with-d1.mjs preview`).
2. Decide on existing `cashew-sync-db` contents before merging:
   - To run the First-Run Setup modal on `main` and restore a `.sqlite` backup: ensure `cashew-sync-db` is empty.
   - To keep an existing standalone token: add `SYNC_TOKEN` as a secret on the unified Worker.
3. Merge `doc` → `main`, then `dev` → `main`.
4. Optionally delete the legacy standalone `cashew-sync-api` Worker once production runs from the unified Worker (keep `cashew-sync-db`).
5. Save `Server URL + Sync Token` (or pairing link) in a password manager and keep periodic manual `.sql`/`.sqlite` backups.
6. Next phase (on a feature branch): simplify the UI around the 5 core workflows.
