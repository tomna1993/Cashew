# Cashew saját web app és szinkronizáció — dokumentáció

Ez a fork (`tomna1993/Cashew`, upstream: `jameskokoska/Cashew`, GPL-3.0) két célt szolgál:
1. **0 €-s saját Web App (PWA)** Androidra, iPhone-ra és asztali gépre — natív iOS 99 $/év Apple Developer díj és 7 napos lejárat nélkül.
2. **Hordozható, vendor lock-in mentes háttérszinkron** (`dev` ág), hogy ne járjon le ~1 óra után a Google Drive webes bejelentkezés.

---

## 1. Architektúra-döntések (miért így?)

| Kérdés | Döntés | Miért? |
|---|---|---|
| Natív iOS app vs. Web App (PWA) | **Web App (PWA)** | Ingyenes Apple ID-s sideload 7 naponta lejár; a fizetős program 99 $/év. A Safariból főképernyőre mentett PWA ingyenes és nem jár le. |
| Hostolás | **Cloudflare Workers (Static Assets)** | 0 € bankkártya nélkül, korlátlan statikus forgalom, 500 build/hó, privát repóval is működik, külön izolált `dev` preview domain minden branchhez. |
| Miért nem GitHub Pages? | Lecserélve Cloudflare-re | Ingyen csak public repo; nincs natív külön domainű branch preview (a Cashew fix `'db'` IndexedDB-t használ, azonos domainen összeütközik a `main` és `dev`). |
| Miért nem Firebase Hosting / Vercel / nyers GCP? | Cloudflare győzött | Nyers GCP kártyát kér; Firebase Spark napi 360 MB hard limit; Vercel Hobby 100 GB/hó + szigorúbb non-commercial korlát. |
| Miért nem R2, hanem D1? | **Cloudflare D1** | D1 ingyenes (5 GB, napi 5M olvasás, 100k írás) **bankkártya nélkül**. Az R2 aktiválása kártyát kér. |
| Miért 4 végpontos REST blob API WebDAV helyett? | **`LIST/GET/PUT/DELETE` + `Bearer` token** | Böngészős PWA-ból a legtöbb WebDAV-szolgáltatón hiányzik a CORS fejléc. A saját 4 végpontos szerződés bármelyik szolgáltatóra 5–10 perc alatt átvihető. |
| Miért nem `vfyuj/cashew-selfhosted` közvetlenül? | Saját ág + 3 ötlet átvétele | A `cashew-selfhosted` online-only (nincs offline queue) és mindig futó Docker szervert igényel. Viszont átvettük belőle a **helyi CanvasKit** és a **`canvaskit` renderer** beállítást, valamint a minimalista backup-API mintát. |

---

## 2. Első kör: GitHub Pages + Google Cloud OAuth (és miért léptünk tovább)

### Flutter-verzió kiválasztása (`budget/` almappa)
- `stable` → elhasalt (`intl 0.20.3` ütközött `budget/pubspec.yaml` `intl: ^0.18.1`-gyel).
- `3.16.9` (Dart `3.2.6`) → elhasalt (`image_picker >=1.1.0` Dart `>=3.3.0`-t kér).
- **`3.19.6`** (Dart `3.3.x` + `intl 0.18.1`) → **sikeres build**.

### Google Cloud beállítás paraméterei
- **Google Drive API** (`drive.googleapis.com`): Enabled
- **People API** (`people.googleapis.com`): Enabled *(e nélkül `403 SERVICE_DISABLED` hibát dobott a `google_sign_in_web` profil-lekérésnél!)*
- **OAuth Consent Screen:** `External`, **Testing** mód, **Test users:** a háztartás Gmail-címei
- **Scopes:** `userinfo.email`, `userinfo.profile`, `drive.appdata` *(mellékletekhez opcionálisan `drive.file`)*
- **OAuth Client ID:** `Web application` típus → **`budget/web/index.html`**, 21. sor (`<meta name="google-signin-client_id" content="...">`). *A `Client Secret` nem kell böngészőben!*
- **Authorized JavaScript origins:** csak a **prod** origin (pl. `https://<user>.github.io` vagy a prod `https://<projekt>.workers.dev`, záró `/` és alútvonal nélkül!). A `dev` preview URL-t **ne** vedd fel, hogy ne írjon az éles Drive-ba.
- **Firebase Auth:** a Google Drive `appDataFolder` szinkron nem használja (az `iframe.js:322` warning ártalmatlan).

### Miért váltottunk el a Google Drive webes szinkrontól?
1. A webes `google_sign_in_web` access token ~1 óra után lejár (csendes belépés nem kap Drive-scope-ot), így újra be kell jelentkezni.
2. iPhone Safarin Flutter `3.19` alapértelmezett Service Workerrel `FetchEvent.respondWith received an error: TypeError: Load failed` és offline fekete képernyő jelentkezett.

---

## 3. Cloudflare Workers (Static Assets) beállítás

A gyökér `wrangler.jsonc` paraméterei:
```jsonc
{
  "name": "cashew-tomna",
  "compatibility_date": "2026-12-01",
  "assets": {
    "directory": "./budget/build/web",
    "not_found_handling": "single-page-application"
  }
}
```

Cloudflare dashboard beállítások (**Workers Builds**):
- **Production branch:** `main`
- **Framework preset:** `None`
- **Path / Root directory:** `/`
- **Build command:**
  ```bash
  git clone https://github.com/flutter/flutter.git -b 3.19.6 --depth 1 /tmp/flutter && /tmp/flutter/bin/flutter config --enable-web --no-analytics && cd budget && /tmp/flutter/bin/flutter pub get && /tmp/flutter/bin/flutter build web --release --base-href "/" --web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/
  ```
- **Deploy command:** `npx wrangler deploy`
- **Preview command:** `npx wrangler preview`
- **Enable Preview builds:** ON
- **Protect with Cloudflare Access:** OFF
- *(A `--web-renderer canvaskit --dart-define=FLUTTER_WEB_CANVASKIT_URL=/canvaskit/` kapcsolók megszüntetik a több MB-os `gstatic.com` CanvasKit letöltést és a mobil HTML-renderer hibákat.)*

---

## 4. Hordozható szinkron-architektúra (`dev` ág)

### API szerződés (`sync-server/`)
- `GET /health` — nyitott állapot-ellenőrzés
- `GET /sync` — `[{name, modifiedTime, size}]`
- `GET /sync/:name` — nyers `.sqlite` letöltés (`application/octet-stream`)
- `PUT /sync/:name` — atomi `.sqlite` feltöltés/felülírás (max. `20 MB`)
- `DELETE /sync/:name` — fájl törlése

Védelem: `Authorization: Bearer <SYNC_TOKEN>` (SHA-256 konstans idejű összehasonlítással), CORS fejlécekkel, path traversal szűréssel (`/^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/` — szóköz és vessző engedett a webes/iOS `getDeviceInfo()` `clientID`-k miatt).

### Cloudflare Worker + D1 (`sync-server/cloudflare-worker/`)
- **512 KB chunking** (`sync_chunks`) a D1 2 MB/sor BLOB-limitje ellen
- **Atomi `env.DB.batch()`** csere (félbehagyott feltöltés nem korrumpálja a DB-t)
- **Telepítés:** lásd [`sync-server/README.md`](../sync-server/README.md)

### Költöztethetőség (`sync-server/portable-node/`)
Ugyanezt a 4 végpontot szolgálja ki egy **nulla függőségű Node + Dockerfile** szerver helyi `./data` mappával (`PORT=8080`, `DATA_DIR=/data`, `SYNC_TOKEN`). Szolgáltató-váltáskor a Cashew-ban csak a **Server URL**-t kell átírni.

### Érintett forrásfájlok (`dev` ág)
- `budget/lib/struct/remoteSyncClient.dart` *(új)* — HTTP adapter (0 új pubspec függőség)
- `budget/lib/struct/defaultPreferences.dart` — `remoteSyncUrl`, `remoteSyncToken`
- `budget/lib/struct/syncClient.dart` — `isCustomSyncConfigured()` elágazás a `createSyncBackup`, `runForceSignIn`, `_syncData` függvényekben
- `budget/lib/widgets/navigationFramework.dart` — Google-exkluzív háttérhívások védelme, auto-sync `isSyncLoggedIn()`-nel
- `budget/lib/widgets/pullDownToRefreshSync.dart`, `navigationSidebar.dart` — `isSyncLoggedIn()`
- `budget/lib/widgets/accountAndBackup.dart` — `GoogleAccountLoginButton` megnyitja az `AccountsPage`-et
- `budget/lib/pages/accountsPage.dart` — `Custom Sync Server (No Google)` beállítás és kezelőkártya (`databaseGlobal.dart` importtal)

---

## 5. UI-, migráció- és biztonsági tippek
- **CSV alkategória-import:** a Cashew CSV-import a `Category` oszlopból ismeri fel a létező alkategóriákat (vagy fő kategóriaként hozza létre, amik 1× *Edit category → Convert Into Subcategory*-val áttehetők). Az ütköző neveket külön kell nevezni, mielőtt alkategóriává alakulnak.
- **Kontraszt / színezés:** `Téma mód`: *Világos*, `Kiemelő szín`: *fehér*, `Material You`: *ki*, világos pasztell főkategóriák és élénk alkategóriák (elkerülve a Cashew akcentszínébe olvadó kékesszürke árnyalatot).
- **Tesztelés `dev` ágon:** előbb helyi `.sqlite` mentéssel próbáld ki a `dev` preview URL-en (külön IndexedDB, nincs éles Drive-írás); ha minden egyezik, merge `dev → main`.
