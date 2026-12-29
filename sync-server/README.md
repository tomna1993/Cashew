# Cashew hordozható szinkron szerver (vendor lock-in mentes)

Ez a 4 végpontos SQLite-szinkron szerver kiváltja a Google Drive webes bejelentkezést egyetlen hosszú életű `Bearer` tokennel.

## API szerződés (mindkét backend pontosan ugyanazt tudja)
- `GET    /health` — egészség-ellenőrzés (nyitott)
- `GET    /sync` — fájlok listázása (`[{name, modifiedTime, size}]`)
- `GET    /sync/:name` — `.sqlite` letöltés
- `PUT    /sync/:name` — atomi `.sqlite` feltöltés/felülírás
- `DELETE /sync/:name` — fájl törlése

Védelem: `Authorization: Bearer <SYNC_TOKEN>` (SHA-256 konstans idejű összehasonlítással).

## 1. Telepítés Cloudflare Workers + D1-re (0 €, bankkártya nélkül)
```bash
cd sync-server/cloudflare-worker
npx wrangler login
npx wrangler d1 create cashew-sync-db
```
Másold be a kapott `database_id` értéket a `wrangler.jsonc` fájlba, majd:
```bash
npx wrangler d1 execute cashew-sync-db --remote --file=schema.sql
npx wrangler secret put SYNC_TOKEN
npx wrangler deploy
```
A végén megkapod a szerver URL-t (pl. `https://cashew-sync-api.<aldomained>.workers.dev`).

## 2. Költözés bármikor bárhová (pl. Docker / VPS / Raspberry Pi)
```bash
cd sync-server/portable-node
docker build -t cashew-sync .
docker run -d --name cashew-sync -p 8080:8080 -e SYNC_TOKEN="ugyanaz-a-token" -v $(pwd)/data:/data cashew-sync
```
A Cashew-ban csak a **Server URL**-t kell átírni — semmilyen kódot nem kell módosítani!
