# Cashew Custom Web App — Technical Documentation

**Repository:** `tomna1993/Cashew` (fork of `jameskokoska/Cashew`, GPL-3.0)  
**Documentation language:** English (strictly Cashew-related technical details only)  
**Branch strategy:** `main` (stable production) · `doc` (documentation) · `dev` (portable custom sync & UI simplification)

---

## 1. Goals & Architecture Decisions

This fork adapts Cashew for lightweight, zero-cost, cross-platform personal use (**Android, iOS, and Desktop**) as a **Web App (PWA)** with minimal maintenance and **no vendor lock-in**.

### Key Architectural Decisions

| Area | Decision | Rationale |
|---|---|---|
| **iOS & cross-platform distribution** | **Web App (PWA)** (`Add to Home Screen`) | Free Apple ID Xcode sideloading expires every **7 days**; Apple Developer Program costs **$99/year**. A Safari Home Screen PWA costs **$0** and never expires. |
| **Web hosting** | **Cloudflare Workers (Static Assets)** | **$0**, no credit card required, unlimited static bandwidth, **500 builds/month**, supports private repos, and provides isolated preview URLs per branch (avoiding IndexedDB collisions). |
| **Why not GitHub Pages?** | Replaced by Cloudflare | Free GitHub Pages requires a public repo and offers no native separate-domain branch previews. Cashew uses a fixed IndexedDB database name (`db`), so `main` and `dev` on the same `github.io` origin would collide. |
| **Why not raw GCP / Firebase Hosting / Vercel?** | Cloudflare selected | Raw GCP requires a billing account; Firebase Hosting Spark has a hard **360 MB/day** egress stop; Vercel Hobby has a 100 GB/month cap and strict non-commercial terms. |
| **Why Cloudflare D1 instead of R2?** | **Cloudflare D1** | D1 free tier (5 GB storage, 5M row reads/day, 100k row writes/day) requires **no credit card**. Activating R2 requires a payment method. |
| **Why a 4-route REST blob API instead of WebDAV?** | `GET/PUT/DELETE /sync` + `Bearer` token | Most hosted WebDAV providers lack browser **CORS** headers needed by PWAs. A tiny 4-route REST contract works identically on Cloudflare D1 and on any Node/Docker/VPS host. |
| **Why not deploy `vfyuj/cashew-selfhosted` directly?** | Kept this fork; adopted 3 learnings | `cashew-selfhosted` is strictly online-only (no offline edits) and requires an always-on Docker server. We kept Cashew's local IndexedDB storage while adopting its CanvasKit flags and minimal backup-API design. |

### Target UI Scope (planned on `dev`)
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
| **`3.19.6`** (Dart `3.3.x` + `intl 0.18.1`) | **Succeeded** | Matches all constraints in `budget/pubspec.yaml` with zero dependency edits. |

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
- `--web-renderer canvaskit`: Prevents Flutter `3.19`'s default `auto` mode from falling back to the legacy HTML renderer on phones (which degraded rendering and could crash iPhone Safari on the Budgets view).
- `--dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/`: Serves CanvasKit from the local `build/web/canvaskit/` copy instead of downloading several MB from `www.gstatic.com` on every launch.

---

## 4. Phase 1: GitHub Pages & Google Cloud OAuth (Historical Reference)

Initially, the fork deployed to GitHub Pages via GitHub Actions (`.github/workflows/deploy-pages.yml`, later removed in favor of Cloudflare Builds).

### Google Cloud Console Setup Parameters
- **APIs enabled:**
  - **Google Drive API** (`drive.googleapis.com`)
  - **People API** (`people.googleapis.com`) — **required!** Without it, `google_sign_in_web` fails with HTTP `403 SERVICE_DISABLED` when fetching `content-people.googleapis.com/v1/people/me`.
- **OAuth Consent Screen:** `External`, **Testing** mode, household Google accounts added under **Test users** (avoids Google verification for personal use).
- **Scopes:**
  - `https://www.googleapis.com/auth/userinfo.email`
  - `https://www.googleapis.com/auth/userinfo.profile`
  - `https://www.googleapis.com/auth/drive.appdata`
  - Optional (attachments only): `https://www.googleapis.com/auth/drive.file`
- **OAuth Client ID:** Type **`Web application`** (`Client Secret` is **not** needed for browser sign-in).
- **Authorized JavaScript origins:** Production origins only (no trailing slash, no sub-path), e.g.:
  - `https://<username>.github.io`
  - `https://<worker-name>.<subdomain>.workers.dev`
  - Do **not** add `dev`/preview origins, preventing accidental writes to the live Google Drive `appDataFolder`.
- **Code location:** `budget/web/index.html`, line 21:
  ```html
  <meta name="google-signin-client_id" content="<YOUR_WEB_CLIENT_ID>.apps.googleusercontent.com">
  ```
- **Firebase note:** Cashew's Google Drive `appDataFolder` sync does **not** use Firebase Auth (`syncClient.dart` uses `googleUser.authHeaders` + `drive.DriveApi` directly). The `iframe.js:322` Firebase unauthorized-domain message in DevTools is harmless for Drive sync.
- **Harmless browser warnings observed during working sync:** `apple-mobile-web-app-capable deprecated`, `iframe.js:322`, `google_sign_in signIn deprecated`, `Cross-Origin-Opener-Policy`, `VideoFrame`, `Error parsing version number`.
- **Successful sync log sequence:** `Creating sync backup` → `LOADING SYNC DB` → `UPDATED WALLET CURRENCY` → `DONE SYNCING` → `Entire app loaded`.
- **403 scope troubleshooting:** If Drive sync reports `Request had insufficient authentication scopes`, sign out in Cashew, revoke access in Google Account permissions, sign back in, and ensure the Google Drive checkbox is explicitly ticked.

### Why We Moved Away from Google Drive Web Sync & GitHub Pages
1. **Expiring web tokens:** Under Google Identity Services (`google_sign_in_web`), silent sign-in on web no longer grants Drive scopes (`budget/lib/widgets/accountAndBackup.dart`), forcing repeated manual re-logins roughly every hour.
2. **iOS Safari PWA offline issues:** Flutter `3.19`'s default `flutter_service_worker.js` `onlineFirst` handler threw `FetchEvent.respondWith received an error: TypeError: Load failed` offline on iPhone Safari, and cold offline launch showed a black screen.
3. **No isolated branch previews:** Free GitHub Pages cannot host private repos or separate-origin preview branches.

---

## 5. Learnings from `vfyuj/cashew-selfhosted`

Reviewing the open-source fork [`vfyuj/cashew-selfhosted`](https://github.com/vfyuj/cashew-selfhosted) surfaced four key insights:
1. Self-hosting CanvasKit (`FLUTTER_WEB_CANVASKIT_URL=/canvaskit/`) removes the blocking multi-MB `gstatic.com` fetch on every load.
2. Forcing `--web-renderer canvaskit` eliminates Flutter `3.19`'s mobile HTML renderer bugs on iOS Safari.
3. Even `cashew-selfhosted` deliberately drops offline editing (strictly online-only server ledger) and requires an always-on Docker host.
4. Keeping file backup/sync down to simple `LIST / GET / PUT / DELETE` endpoints keeps the server trivial and portable.

*(Note: `cashew-selfhosted` upgraded to Flutter `3.44.0`, noting a fix for iOS 26 Safari password autofill.)*

---

## 6. Phase 2: Cloudflare Workers (Static Assets) Configuration

This fork uses Cloudflare's unified **Workers Builds** pipeline rather than legacy Cloudflare Pages, building directly inside Cloudflare's build environment (consuming **0 GitHub Actions minutes**).

### Root `wrangler.jsonc`
On **`dev`** (and to be merged into `main` for preview deploys):
```jsonc
{
  "name": "cashew-tomna",
  "compatibility_date": "2026-12-01",
  "assets": {
    "directory": "./budget/build/web",
    "not_found_handling": "single-page-application"
  },
  "previews": {}
}
```
> **Important:** Wrangler `4.x` requires `"previews": {}` in `wrangler.jsonc`; without it, `npx wrangler preview` fails with *"Your Wrangler configuration is missing a `previews` block"*.

### Cloudflare Dashboard Settings
| Setting | Value |
|---|---|
| **Production branch** | `main` |
| **Framework preset** | `None` |
| **Path / Root directory** | `/` |
| **Build command** | See Section 3 (`flutter build web --release --base-href "/" --web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/`) |
| **Deploy command** | `npx wrangler deploy` |
| **Preview command** | `npx wrangler preview` |
| **Enable Preview builds** | Enabled (`true`) |
| **Protect with Cloudflare Access** | Disabled (`false`) for initial PWA usability |
| **Optional Build watch paths** | `budget/**` (avoids rebuilding on doc-only commits) |

### Safe `dev` Branch Testing Pattern
Because Cashew stores its web SQLite database in IndexedDB under the fixed name **`db`** (`budget/lib/database/platform/web.dart`):
- **Never** host `dev` under a sub-path of the production origin (e.g., `/dev/`).
- **Always** test `dev` on its separate preview origin (`*.workers.dev`), without adding that preview URL to Google OAuth origins.
- Export a local `.sqlite` backup from production and restore it inside `dev` to compare balances, categories, and UI safely with zero risk to live data.

---

## 7. Phase 3: Portable 4-Route Custom Sync Architecture (`dev` Branch)

Cashew's native sync (`budget/lib/struct/syncClient.dart`) already exchanges per-device SQLite snapshot files named `sync-<clientID>.sqlite`. Replacing Google Drive only requires a tiny file-sync adapter — keeping all table-merging, conflict handling, delete logs, and local IndexedDB offline persistence intact.

### REST API Contract (`sync-server/`)
| Route | Auth | Purpose |
|---|---|---|
| `GET /health` | None | Health check (`{"status":"ok","backend":"..."}`) |
| `GET /sync` | `Bearer` | List files (`[{name, modifiedTime, size}]`) |
| `GET /sync/:name` | `Bearer` | Download raw `.sqlite` bytes (`application/octet-stream`) |
| `PUT /sync/:name` | `Bearer` | Atomic upload/replace (max `20 MB`) |
| `DELETE /sync/:name` | `Bearer` | Delete file and its chunks |

**Security & correctness details:**
- **Auth:** `Authorization: Bearer <SYNC_TOKEN>` verified using SHA-256 constant-time byte comparison. Store `SYNC_TOKEN` only as a Worker secret / environment variable — never commit it.
- **CORS:** `Access-Control-Allow-Origin: *`, `GET, PUT, DELETE, OPTIONS`, `Authorization, Content-Type`.
- **Filename validation:** `/^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/` (blocks `..`, `/`, and `\`). Spaces and commas are intentionally permitted because Cashew's `getDeviceInfo()` (`budget/lib/functions.dart:1107`) generates values like `Macintosh intel m` on web and `iPhone15,4` on iOS.
- **D1 chunking:** Because Cloudflare D1 enforces a **2 MB max row/BLOB limit**, `sync-server/cloudflare-worker/src/index.js` splits payloads into **512 KB binary chunks** across `sync_chunks` and commits metadata + chunks atomically via `env.DB.batch()`.

### D1 Schema (`sync-server/cloudflare-worker/schema.sql`)
```sql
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

### Deploying the Cloudflare Worker + D1 Backend
```bash
cd sync-server/cloudflare-worker
npx wrangler login
npx wrangler d1 create cashew-sync-db
# Put the returned database_id into wrangler.jsonc under binding "DB"
npx wrangler d1 execute cashew-sync-db --remote --file=schema.sql
npx wrangler secret put SYNC_TOKEN   # e.g. openssl rand -base64 32
npx wrangler deploy
```
> If `wrangler d1 create` appends a second binding (`cashew_sync_db`), it is harmless; the Worker reads `env.DB`.

### Migrating Off Cloudflare (Zero Lock-In)
`sync-server/portable-node/` provides a zero-dependency Node.js server + `Dockerfile` implementing the exact same 4 routes against a local `./data` directory (`PORT=8080`, `DATA_DIR=/data`, `SYNC_TOKEN`). To leave Cloudflare, run that container on any VPS, Raspberry Pi, or Docker host and update only **Server URL** inside Cashew's *Server Settings*.

### Client Files Modified on `dev`
| File | Change |
|---|---|
| `budget/lib/struct/remoteSyncClient.dart` *(new)* | Portable 4-route HTTP client (reuses existing `http` dependency; zero new packages) |
| `budget/lib/struct/defaultPreferences.dart` | Adds `remoteSyncUrl` and `remoteSyncToken` defaults |
| `budget/lib/struct/syncClient.dart` | Branches `createSyncBackup`, `runForceSignIn`, and `_syncData` on `isCustomSyncConfigured()`; adds `skipTimeout`; fails silently on offline auto-upload; skips web popup guard for custom sync |
| `budget/lib/widgets/navigationFramework.dart` | Guards Google/Firebase-only background calls when `googleUser == null`; enables auto-sync via `isSyncLoggedIn()` |
| `budget/lib/widgets/pullDownToRefreshSync.dart` | Enables pull-to-refresh when `isSyncLoggedIn()` |
| `budget/lib/widgets/navigationSidebar.dart` | Shows sync button when `isSyncLoggedIn()` |
| `budget/lib/widgets/accountAndBackup.dart` | Opens `AccountsPage` directly from `GoogleAccountLoginButton` (exposes both Google and Custom Sync; avoids null `googleUser!` crashes) |
| `budget/lib/pages/accountsPage.dart` | Adds `Custom Sync Server (No Google)` setup dialog and active status card (`Sync Now`, `Server Settings`, `Reset remote sync files`, `Disconnect`); imports `databaseGlobal.dart` for `sharedPreferences` |

---

## 8. CSV Migration, Subcategories & UI Setup Reference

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
- Before re-importing CSV data, always wipe both local data and remote sync state:
  1. `More → Settings & Customization → About Cashew → Delete All Data`
  2. `More → Login / Backup (or Account) → Sync/Devices → Reset Sync`
  3. (Or clear site data for the web origin in browser settings.)
- Set the default wallet currency (e.g., `EUR`) **before** importing so newly created wallets do not default to `USD`.
- Verify any test rows do not accidentally carry `repeat every 1 month` in the `extra` column when checking exports.

---

## 9. Verification Checklist & Next Steps

### Completed Checks on `dev`
- Cloudflare `dev` Flutter `3.19.6` web compilation: **0 Dart errors** (`58.9s` after adding `databaseGlobal.dart` import to `accountsPage.dart`).
- Cloudflare Worker D1 mock end-to-end test: **passed** (1.2 MB 3-chunk binary round-trip with D1 `number[]` BLOB emulation, CORS, timing-safe auth, spaces/commas in web filenames, traversal `400`, shrinking-file chunk cleanup, delete/`404`).
- `node --check` passed on both `cloudflare-worker/src/index.js` and `portable-node/server.js`.
- `wrangler.jsonc` valid JSON with `"previews": {}`.

### Remaining Steps
1. Finish deploying `cashew-sync-api` Worker + D1 (`schema.sql`, `SYNC_TOKEN` secret, `wrangler deploy`).
2. Confirm the `dev` Cloudflare preview deploy passes with `"previews": {}` and CanvasKit flags.
3. Restore a production `.sqlite` backup on `dev`, configure `Custom Sync Server (No Google)`, and test two-device round-trip sync without Google Sign-In.
4. Merge `dev` into `main` once validated.
5. Plan incremental UI simplification on a new branch covering the 5 target workflows.
