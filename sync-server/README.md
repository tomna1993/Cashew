# Cashew hordozható szinkron szerver (vendor lock-in mentes)

Ez a 4 végpontos SQLite-szinkron szerver kiváltja a Google Drive webes bejelentkezést egyetlen hosszú életű `Bearer` tokennel. Nem függ egyetlen felhőszolgáltatótól sem: ugyanazt az API-t futtatja a **Cloudflare Worker + D1** és a **portable Node/Docker** szerver is.

Teljes háttér és döntési napló: [`../docs/SAJAT_DOKUMENTACIO.md`](../docs/SAJAT_DOKUMENTACIO.md)

## API szerződés (mindkét backend pontosan ugyanazt tudja)
- `GET    /health` — állapot-ellenőrzés (nyitott, `{"status":"ok","backend":"..."}`)
- `GET    /sync` — fájlok listázása (`[{name, modifiedTime, size}]`)
- `GET    /sync/:name` — nyers `.sqlite` letöltés (`application/octet-stream`)
- `PUT    /sync/:name` — atomi `.sqlite` feltöltés/felülírás (max. `20 MB`)
- `DELETE /sync/:name` — fájl és chunkok törlése

**Védelem és részletek:**
- `Authorization: Bearer <SYNC_TOKEN>` (SHA-256 konstans idejű összehasonlítás)
- Teljes CORS fejlécek (`*`, `GET, PUT, DELETE, OPTIONS`, `Authorization, Content-Type`)
- Fájlnév-ellenőrzés: `/^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/` (`..`, `/`, `\` tiltva; szóköz és vessző engedett a webes/iOS `clientID`-k miatt)
- D1 verzióban **`512 KB`-os chunking** (a D1 2 MB/sor BLOB-limitje ellen) + atomi `env.DB.batch()`

## 1. Telepítés Cloudflare Workers + D1-re (0 €, bankkártya nélkül)
```bash
cd sync-server/cloudflare-worker
npx wrangler login
npx wrangler d1 create cashew-sync-db
```
Másold be a kapott `database_id` értéket a `wrangler.jsonc` fájlba (`binding: "DB"`), majd:
```bash
npx wrangler d1 execute cashew-sync-db --remote --file=schema.sql
npx wrangler secret put SYNC_TOKEN   # pl. openssl rand -base64 32
npx wrangler deploy
```
A végén megkapod a szerver URL-t (pl. `https://cashew-sync-api.<aldomained>.workers.dev`).

> **Megjegyzés:** ha a `wrangler d1 create` automatikusan hozzáad egy második `d1_databases` bindingot (`cashew_sync_db`), az nem okoz hibát — a Worker az `env.DB` bindingot használja. A `SYNC_TOKEN` titkot **soha** ne commitold gitbe!

## 2. Költözés bármikor bárhová (Docker / VPS / Raspberry Pi)
```bash
cd sync-server/portable-node
docker build -t cashew-sync .
docker run -d --name cashew-sync -p 8080:8080 -e SYNC_TOKEN="ugyanaz-a-token" -v $(pwd)/data:/data cashew-sync
```
Környezeti változók: `SYNC_TOKEN` (kötelező), `PORT` (alapért. `8080`), `DATA_DIR` (alapért. `./data`).  
A Cashew-ban csak a **Server URL**-t kell átírni (*Login / Backup → Server Settings*) — **semmilyen kódot nem kell módosítani**!

## 3. Csatlakozás a Cashew `dev` web appból
1. Nyisd meg a `dev` preview URL-t (izolált `IndexedDB`).
2. Szükség esetén tölts be egy prod-ból exportált `.sqlite` biztonsági mentést.
3. **Login / Backup → `Custom Sync Server (No Google)`** → add meg a **Server URL**-t és a **Bearer Token**-t → **`Save & Sync`**.
