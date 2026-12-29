# Cashew Portable Sync Server (Zero Vendor Lock-In)

A tiny 4-route SQLite snapshot sync server replacing expiring Google Drive web OAuth logins with a single long-lived `Bearer` token. Both backends implement the exact same REST contract:
- **Cloudflare Workers + D1** (`cloudflare-worker/`): $0, no credit card required
- **Portable Node.js + Docker** (`portable-node/`): zero external dependencies, runs on any VPS, Raspberry Pi, or Docker host

Full technical documentation: [`../docs/DOCUMENTATION.md`](../docs/DOCUMENTATION.md) (on `doc` / `main`) · AI agent context: [`../agents.html`](../agents.html).

## API Contract
- `GET    /health` — Health check (open, returns `{"status":"ok","backend":"..."}`)
- `GET    /sync` — List files (`[{name, modifiedTime, size}]`)
- `GET    /sync/:name` — Download raw `.sqlite` bytes (`application/octet-stream`)
- `PUT    /sync/:name` — Atomic `.sqlite` upload/replace (max `20 MB`)
- `DELETE /sync/:name` — Delete file and chunks

**Security & correctness details:**
- `Authorization: Bearer <SYNC_TOKEN>` verified via SHA-256 constant-time comparison
- Full CORS headers (`*`, `GET, PUT, DELETE, OPTIONS`, `Authorization, Content-Type`)
- Filename validation: `/^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/` (blocks `..`, `/`, `\`; allows spaces and commas produced by Cashew's `getDeviceInfo()` on web/iOS)
- D1 backend splits files into **512 KB chunks** (avoiding D1's 2 MB max row/BLOB limit) and commits atomically via `env.DB.batch()`

## 1. Deploy to Cloudflare Workers + D1
```bash
cd sync-server/cloudflare-worker
npx wrangler login
npx wrangler d1 create cashew-sync-db
```
Paste the returned `database_id` into `wrangler.jsonc` under `binding: "DB"`, then run:
```bash
npx wrangler d1 execute cashew-sync-db --remote --file=schema.sql
npx wrangler secret put SYNC_TOKEN   # e.g. openssl rand -base64 32
npx wrangler deploy
```
> If `wrangler d1 create` appends a second `d1_databases` binding (`cashew_sync_db`), it is harmless; the Worker uses `env.DB`. Never commit `SYNC_TOKEN` to Git.

## 2. Migrate Off Cloudflare Anytime (Docker / VPS / Raspberry Pi)
```bash
cd sync-server/portable-node
docker build -t cashew-sync .
docker run -d --name cashew-sync -p 8080:8080 -e SYNC_TOKEN="same-token" -v $(pwd)/data:/data cashew-sync
```
Environment variables: `SYNC_TOKEN` (required), `PORT` (default `8080`), `DATA_DIR` (default `./data`).  
In Cashew, update only **Server URL** under *Login / Backup → Server Settings* — zero code changes required.

## 3. Connect from Cashew (`dev` Branch)
1. Open the isolated `dev` preview URL.
2. Optionally restore a `.sqlite` backup exported from production.
3. Navigate to **Login / Backup → `Custom Sync Server (No Google)`**, enter **Server URL** and **Bearer Token**, then tap **`Save & Sync`**.

### Pair Additional Devices via QR Code (No Camera Permission Needed)
1. On an already-connected device, open **Login / Backup** and tap **`Pair Device (QR)`**.
2. Scan the QR code with the new phone's **native Camera app** (or tap **`Copy Link`** and send it privately).
3. The link uses a URL hash fragment (`#sync=<base64url>`), so credentials are **never** sent to the web server or logged.
4. On load, Cashew strips the fragment from the address bar immediately and prompts once for **`Connect & Sync`** (works both before and after onboarding).
