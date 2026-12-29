<div align="center">
  <img alt="Cashew Icon" src="promotional/icons/icon.png" width="110px">
  <h1>Cashew — Web App Fork</h1>
  <p><strong>Self-hosted, web-only PWA budget &amp; expense tracker with zero Google dependency, optional Cloudflare Workers + D1 sync, zero-CLI first-run setup, and QR code device pairing.</strong></p>
  <p>
    <a href="docs/DOCUMENTATION.md">Technical Docs</a> ·
    <a href="agents.html">AI Agent Context</a> ·
    <a href="sync-server/README.md">Sync Server API</a> ·
    <a href="LICENSE">GPL-3.0 License</a>
  </p>
</div>

---

## Overview

This repository is a **web-only fork** of [`jameskokoska/Cashew`](https://github.com/jameskokoska/Cashew) (GPL-3.0), focused exclusively on running as a **Progressive Web App (PWA)** in desktop and mobile browsers (*Add to Home Screen* on iOS Safari, Android Chrome, and desktop).

### What Changed in This Fork
- **Web App (PWA) only** — native Android and iOS builds are not targeted (removed in the web-only cleanup branch).
- **Google Sign-In & Google Drive sync removed** — no Google Cloud project, no OAuth consent screen, no expiring ~1-hour web tokens, no `origin_mismatch` errors.
- **Unified Cloudflare Workers + D1 deployment** — a single Worker serves both the Flutter web app (`ASSETS`) and the `/sync` API backed by Cloudflare D1 (free tier, no credit card required).
- **Zero-CLI First-Run Setup** — opening a fresh deployment automatically detects an uninitialized database (`GET /sync/status`), generates a 192-bit token in the browser, prompts you to save **Server URL + Sync Token** in your password manager, locks the server atomically with a **SHA-256 hash** (`POST /sync/setup`), and immediately displays a pairing QR code.
- **QR Code + `#sync=<base64url>` Device Pairing** — scan the QR code with your phone's **native Camera app** (no in-app camera permission required). Credentials stay in the URL hash fragment (never sent to the server or logged) and are stripped from the address bar immediately via `history.replaceState`.
- **Portable, Zero Lock-In Backend** — `sync-server/portable-node/` provides a zero-dependency Node.js + Docker server implementing the exact same REST API as Cloudflare Workers + D1.
- **Manual Backups Always Available** — export/import full database backups (`.sql`/`.sqlite`) and CSV files anytime under **Sync & Backup** and **Settings**.
- **Self-Hosted CanvasKit** — built with `--web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/` so phones do not fall back to the legacy HTML renderer or fetch CanvasKit from `gstatic.com`.
- **Automated `dev` Preview Isolation** — `scripts/wrangler-with-d1.mjs` resolves or auto-creates a separate `cashew-sync-db-dev` D1 database for preview builds without committing any personal `database_id` to Git.

---

## Features

- **Budgets & Goals:** Custom time periods, monthly/weekly/daily/one-time budgets, per-category spending limits, past budget history, and saving/spending goals.
- **Transactions:** Expenses, income, transfers, upcoming transactions, subscriptions, repeating transactions, borrowed (debt), and lent (credit).
- **Categories & Subcategories:** Custom icons, colors, and collision-free subcategories (resolved from the `Category` column on CSV import).
- **Accounts & Currencies:** Multiple accounts/wallets, multi-currency conversion rates, and quick switching.
- **Search & Filters:** Filter transactions by date, category, amount, account, and notes.
- **Themes:** Light and Dark mode with custom accent colors.
- **Local-First Storage:** Drift SQLite stored in the browser's IndexedDB (`db`), with optional self-hosted cross-device sync.
- **Manual Backup & CSV:** Full database export/import and 6-column CSV import/export (`Date,Amount,Category,Title,Note,Account`).

> **Note:** Native-only upstream features (app store builds, home-screen widgets, Android notification scraping, in-app purchases, Google Sheets/Drive/Gmail integrations, and Firebase deployments) are not part of this web-only fork.

---

## Install & Self-Host

### Option 1: Cloudflare Workers + D1 (Recommended — $0, No Credit Card)

One Worker serves both the web app and the sync API with no local CLI steps required.

1. **Fork (or clone) this repository** to your GitHub account.
2. Open the **Cloudflare Dashboard → Workers & Pages → Create → Import a repository** and select your fork.
3. Configure **Build settings** exactly as follows:

   | Setting | Value |
   |---|---|
   | **Production branch** | `main` |
   | **Framework preset** | `None` |
   | **Path / Root directory** | `/` |
   | **Build command** | `git clone https://github.com/flutter/flutter.git -b 3.19.6 --depth 1 /tmp/flutter && /tmp/flutter/bin/flutter config --enable-web --no-analytics && cd budget && /tmp/flutter/bin/flutter pub get && /tmp/flutter/bin/flutter build web --release --base-href "/" --web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/` |
   | **Deploy command** | `node scripts/wrangler-with-d1.mjs deploy` |
   | **Preview command** | `node scripts/wrangler-with-d1.mjs preview` |
   | **Enable Preview builds** | **On** |
   | **Protect with Cloudflare Access** | **Off** (for PWA installability) |

   > **D1 permissions note:** If your Cloudflare Workers Builds API token has D1 Edit permission, `scripts/wrangler-with-d1.mjs` automatically creates and binds `cashew-sync-db` (production) and `cashew-sync-db-dev` (previews). If the build reports missing D1 permissions, create the database(s) once in **Storage & Databases → D1** and pass their UUIDs via **Settings → Build → Variables and Secrets** (`D1_DATABASE_ID` and `D1_PREVIEW_DATABASE_ID`).  
   > **Security note:** On a freshly deployed public URL, the first visitor can claim `/sync/setup`. Either open it right after deploy, or set a `SYNC_TOKEN` secret on the Worker ahead of time to pre-lock it.

4. **First-time setup (in your browser):**
   - Open your deployed `https://<worker>.<subdomain>.workers.dev` URL.
   - The **`Set Up Cloud Sync`** dialog opens automatically.
   - Click **`Copy All for Password Manager`** and save the **Server URL** and **Sync Token** securely.
   - Check *"I saved my Server URL and Sync Token"* and click **`Activate Sync`**.
   - Scan the displayed **QR code** with your phone's camera (or copy the `#sync=...` link) and tap **`Connect & Sync`**.

5. **Install as a PWA (iOS, Android & Desktop):**
   See [Installing on Android & iOS (PWA)](#installing-on-android--ios-pwa) below.

---

### Option 2: Portable Node.js + Docker Sync Server (Zero Lock-In)

Run the sync API on any VPS, Raspberry Pi, NAS, or Docker host using the exact same REST contract:

```bash
cd sync-server/portable-node
docker build -t cashew-sync .
docker run -d --name cashew-sync \
  -p 8080:8080 \
  -e SYNC_TOKEN="replace-with-a-strong-random-token" \
  -v $(pwd)/data:/data \
  cashew-sync
```

- `SYNC_TOKEN` is optional: omit it to enable the one-time `POST /sync/setup` lock (saved as a SHA-256 hash in `data/.sync-config.json`).
- Point Cashew to the new server via **Sync & Backup → Server Settings** (only **Server URL** changes; no app code changes needed).
- Full API contract: [`sync-server/README.md`](sync-server/README.md).

---

### Option 3: Local Web Build (Optional)

Requires **Flutter `3.19.6`** (Dart `3.3.x` + `intl 0.18.1` — newer stable Flutter releases fail `pub get` on `intl ^0.20.3`, and `3.16.9` fails on `image_picker >=1.1.0`):

```bash
cd budget
flutter config --enable-web
flutter pub get
flutter build web --release --base-href "/" --web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/
```

The production bundle is written to `budget/build/web/`.

---

## Installing on Android & iOS (PWA)

This fork runs entirely in the browser as a **Progressive Web App (PWA)** — no App Store, Google Play, or sideloading required.

### iOS (iPhone / iPad)
> Use **Safari** (not in-app browsers) for Home Screen PWA installation.
1. Open your deployed Cashew URL in **Safari** (or scan the pairing QR code from an already-connected device).
2. Tap the **Share** button (`□↑`) in the browser toolbar.
3. Scroll down and tap **Add to Home Screen**.
4. Keep **Open as Web App** enabled (when shown) and tap **Add**.
5. Launch **Cashew** from your Home Screen — it opens full-screen without browser bars.

### Android
1. Open your deployed Cashew URL in **Chrome** (or scan the pairing QR code from an already-connected device).
2. Tap the **Menu** button (`⋮`) in the top-right corner.
3. Tap **Install app** (or **Add to Home screen**).
4. Confirm with **Install** and launch **Cashew** from your Home Screen or app drawer.

> **Important:** After adding the app to your Home Screen, browser storage can be isolated from the regular browser tab (especially on iOS Safari). If you paired the device before installing to the Home Screen, open the pairing QR link again once from the installed app if needed (or scan the QR code and open it directly).

---

## Offline Mode & Automatic Sync

Cashew is **local-first**: every transaction, edit, category, account, and deletion is saved immediately to your browser's local **IndexedDB** SQLite database (`db`), even when you have **no internet connection**.

- **Working offline:** Entries saved while offline remain safely stored locally across app closes and reloads. Automatic background upload attempts fail silently while offline (with a 5-second debounce after edits; `syncEveryChange` is enabled by default on web) so your workflow is never interrupted.
- **Syncing when back online:** Local changes are uploaded and merged with your self-hosted sync server on:
  - the **next edit** (after a 5-second debounce),
  - **reopening or reloading** the app,
  - **pulling down to refresh** inside the app, or
  - tapping **`Sync Now`** under **Sync & Backup** (or the sidebar sync button).
  *(The app does not currently attach a browser `window.online` listener for instant mid-session reconnect uploads.)*
- **Important iOS Safari caveat:** An **already-open** tab or PWA continues saving locally offline. However, on a **cold launch with no internet connection**, Flutter `3.19`'s default `flutter_service_worker.js` `onlineFirst` handler can throw `TypeError: Load failed` or display a black screen in iOS Safari. Test cold offline launches on your device before relying on them without connectivity.

---

## Backup & Data Recovery

- `SYNC_TOKEN` is **only an API access key**, not an encryption key — losing it never destroys your data.
- Full local copies live in every paired device's IndexedDB, and full SQLite snapshots live in D1 (`sync_files` + `sync_chunks`).
- Rotate a forgotten token anytime in Cloudflare with `npx wrangler secret put SYNC_TOKEN` (zero data loss).
- Because sync mirrors deletions across devices, periodically export a manual backup via **Sync & Backup → Export Data File** (or **Settings → Import & Export → Export CSV**) and store it somewhere safe.

---

## Known Limitations

- **iOS Safari offline PWA boot:** Flutter `3.19`'s default `flutter_service_worker.js` `onlineFirst` handler can fail on cold offline launches in iOS Safari (`TypeError: Load failed` or black screen). Verify offline behavior on your target device before relying on it offline.
- **CSV subcategory uniqueness:** Cashew resolves subcategories via the `Category` column; names must be globally unique (case-insensitive) across parent categories to avoid merging.
- **UI readability tip:** Under **Theme**, using Light mode with a white accent color and Material You turned off prevents category colors from clashing with selected subcategory pills (upstream Issue #206).
- **Legacy packages:** `google_sign_in` and `firebase_*` remain in `budget/pubspec.yaml` temporarily to avoid Flutter `3.19.6` dependency churn, though they are unreachable from the UI and startup flows.

---

## Documentation

- [`docs/DOCUMENTATION.md`](docs/DOCUMENTATION.md) — Architecture decisions, hosting comparison, Cloudflare Workers + D1 details, first-run setup, QR pairing, CSV migration notes, and rollout checklist.
- [`agents.html`](agents.html) — Concise repository invariants and technical context for AI coding agents.
- [`sync-server/README.md`](sync-server/README.md) — REST API contract for Cloudflare Worker + D1 and portable Node.js/Docker backends.

---

## Bundled Packages & License

This repository bundles modified versions of two discontinued packages inside `budget/packages/`:
- [`implicitly_animated_reorderable_list`](https://pub.dev/packages/implicitly_animated_reorderable_list)
- [`sliding_sheet`](https://pub.dev/packages/sliding_sheet)

Original project by James Kokoska: [`jameskokoska/Cashew`](https://github.com/jameskokoska/Cashew).  
Licensed under the **GNU General Public License v3.0 (GPL-3.0)** — see [`LICENSE`](LICENSE).
