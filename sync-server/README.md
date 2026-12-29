# Cashew Portable Sync Server (Zero Vendor Lock-In)

A tiny SQLite snapshot sync server replacing expiring Google Drive web OAuth logins with a single long-lived `Bearer` token. Both backends implement the exact same REST contract:
- **Cloudflare Workers + D1** (`cloudflare-worker/`): $0, no credit card required
- **Portable Node.js + Docker** (`portable-node/`): zero external dependencies, runs on any VPS, Raspberry Pi, or Docker host

Full technical documentation: [`../docs/DOCUMENTATION.md`](../docs/DOCUMENTATION.md) (on `doc` / `main`) · AI agent context: [`../agents.html`](../agents.html).

## API Contract
- `GET    /health` — Health check (open, returns `{"status":"ok","backend":"..."}`)
- `GET    /sync/status` — Initialization status (open, returns `{"initialized":bool,"dbConfigured":bool,"setupAvailable":bool,"backend":"..."}`)
- `POST   /sync/setup` — One-time setup (only allowed when uninitialized and database is empty; stores SHA-256 hash of a 16–256 char token and locks permanently)
- `GET    /sync` — List files (`[{name, modifiedTime, size}]`)
- `GET    /sync/:name` — Download raw `.sqlite` bytes (`application/octet-stream`)
- `PUT    /sync/:name` — Atomic `.sqlite` upload/replace (max `20 MB`)
- `DELETE /sync/:name` — Delete file and chunks

**Security & correctness details:**
- `Authorization: Bearer <token>` verified via SHA-256 constant-time comparison
- Full CORS headers (`*`, `GET, POST, PUT, DELETE, OPTIONS`, `Authorization, Content-Type`)
- Filename validation: `/^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/` (blocks `..`, `/`, `\`; allows spaces and commas produced by Cashew's `getDeviceInfo()` on web/iOS)
- D1 backend auto-creates tables (`sync_config`, `sync_files`, `sync_chunks`) on first request and splits files into **512 KB chunks** (avoiding D1's 2 MB max row/BLOB limit) committed atomically via `env.DB.batch()`
- Safety guard: if `sync_files` already contains data and neither `SYNC_TOKEN` nor `sync_config.token_hash` is set, `/sync/setup` fails closed (`409`)

## 1. Zero-CLI Unified Cloudflare Deployment (Web App + Sync API + D1)
The root `wrangler.jsonc` binds the Flutter web assets (`ASSETS`), the sync Worker (`main`), and a D1 database (`DB`, `database_name: "cashew-sync-db"` without a hardcoded `database_id`).
- When deploying a fresh instance (e.g. via the **Deploy to Cloudflare** button or `npx wrangler deploy` with D1 permissions), Cloudflare automatically provisions `cashew-sync-db`.
- For **Cloudflare Workers Preview builds** (`npx wrangler preview` beta requires an explicit `database_id` inside `previews.d1_databases` and does not inherit top-level bindings), set the Preview command to:
  ```bash
  node scripts/wrangler-with-d1.mjs preview
  ```
  It automatically looks up or creates `cashew-sync-db-dev` (or reads `D1_PREVIEW_DATABASE_ID` from Build Variables) and injects it into a temporary config file without committing any personal `database_id` to Git. You can optionally use `node scripts/wrangler-with-d1.mjs deploy` (or `D1_DATABASE_ID`) for production deploys too.
- On the first visit to the deployed app, Cashew detects `GET /sync/status` returning `setupAvailable: true`, generates a strong random token in the browser, prompts you to save **Server URL + Sync Token** in your password manager, locks the server via `POST /sync/setup`, and immediately shows the **QR code + `#sync=...` pairing link** for additional devices.
- If a `SYNC_TOKEN` secret is already set on the Worker, first-run setup is skipped and locked permanently.

## 2. Optional Standalone Worker Deployment (CLI)
```bash
cd sync-server/cloudflare-worker
npx wrangler login
npx wrangler d1 create cashew-sync-db
```
Paste the returned `database_id` into `wrangler.jsonc` under `binding: "DB"`, then run:
```bash
npx wrangler secret put SYNC_TOKEN   # optional; omit to use browser first-run setup
npx wrangler deploy
```
> Running `schema.sql` manually is optional because the Worker auto-creates tables on first request. Never commit `SYNC_TOKEN` or personal `database_id` values to Git.

## 3. Migrate Off Cloudflare Anytime (Docker / VPS / Raspberry Pi)
```bash
cd sync-server/portable-node
docker build -t cashew-sync .
docker run -d --name cashew-sync -p 8080:8080 -e SYNC_TOKEN="same-token" -v $(pwd)/data:/data cashew-sync
```
Environment variables: `SYNC_TOKEN` (optional; if omitted, one-time `POST /sync/setup` persists a SHA-256 hash to `data/.sync-config.json`), `PORT` (default `8080`), `DATA_DIR` (default `./data`).  
In Cashew, update only **Server URL** under *Login / Backup → Server Settings* — zero code changes required.

## 4. Pair Additional Devices via QR Code (No Camera Permission Needed)
1. On an already-connected device, open **Login / Backup** and tap **`Pair Device (QR)`**.
2. Scan the QR code with the new phone's **native Camera app** (or tap **`Copy Link`** and send it privately).
3. The link uses a URL hash fragment (`#sync=<base64url>`), so credentials are **never** sent to the web server or logged.
4. On load, Cashew strips the fragment from the address bar immediately and prompts once for **`Connect & Sync`** (works both before and after onboarding).
