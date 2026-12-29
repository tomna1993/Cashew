// Vendor-agnostic SQLite blob sync API running on Cloudflare Workers + D1.
// Can run standalone OR unified with static web assets (env.ASSETS) for zero-CLI setup.
//
// Routes:
//   GET    /health
//   GET    /sync/status   (open: reports whether sync server is initialized)
//   POST   /sync/setup    (one-time lock: stores SHA-256 hash of initial token if uninitialized)
//   GET    /sync
//   GET    /sync/:name
//   PUT    /sync/:name
//   DELETE /sync/:name
//
// Optional secret (pre-locks server and overrides D1 first-run setup):
//   wrangler secret put SYNC_TOKEN

const CHUNK_SIZE = 512 * 1024; // 512 KB (safely under D1's 2 MB row/BLOB limit)
const MAX_UPLOAD_BYTES = 20 * 1024 * 1024; // 20 MB safety cap
const MAX_SETUP_BODY_BYTES = 4096;
const MIN_TOKEN_LENGTH = 16;
const MAX_TOKEN_LENGTH = 256;
const FILE_NAME_RE =
  /^(?:sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite|settings-[A-Za-z0-9._-]{1,64}\.json)$/;

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Access-Control-Max-Age": "86400",
};

let schemaPromise = null;

function jsonResponse(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...CORS_HEADERS,
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
    },
  });
}

async function ensureSchema(db) {
  if (!schemaPromise) {
    schemaPromise = db
      .batch([
        db.prepare(
          "CREATE TABLE IF NOT EXISTS sync_config (key TEXT PRIMARY KEY, value TEXT NOT NULL)"
        ),
        db.prepare(
          "CREATE TABLE IF NOT EXISTS sync_files (" +
            "name TEXT PRIMARY KEY, " +
            "modified_time TEXT NOT NULL, " +
            "size INTEGER NOT NULL, " +
            "chunk_count INTEGER NOT NULL)"
        ),
        db.prepare(
          "CREATE TABLE IF NOT EXISTS sync_chunks (" +
            "name TEXT NOT NULL, " +
            "idx INTEGER NOT NULL, " +
            "data BLOB NOT NULL, " +
            "PRIMARY KEY (name, idx), " +
            "FOREIGN KEY (name) REFERENCES sync_files(name) ON DELETE CASCADE)"
        ),
      ])
      .catch((err) => {
        schemaPromise = null;
        throw err;
      });
  }
  await schemaPromise;
}

async function sha256Bytes(text) {
  const buf = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest("SHA-256", buf);
  return new Uint8Array(digest);
}

function bytesToHex(bytes) {
  let hex = "";
  for (let i = 0; i < bytes.length; i++) {
    hex += bytes[i].toString(16).padStart(2, "0");
  }
  return hex;
}

function hexToBytes(hex) {
  if (typeof hex !== "string" || hex.length !== 64 || !/^[0-9a-f]{64}$/i.test(hex)) {
    return null;
  }
  const out = new Uint8Array(32);
  for (let i = 0; i < 32; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function timingSafeEqualsBytes(a, b) {
  if (!a || !b || a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

async function getAuthState(env) {
  const envToken = (env.SYNC_TOKEN || "").trim();
  if (envToken) {
    return {
      initialized: true,
      dbConfigured: Boolean(env.DB),
      setupAvailable: false,
      tokenHashBytes: await sha256Bytes(envToken),
    };
  }

  if (!env.DB) {
    return {
      initialized: false,
      dbConfigured: false,
      setupAvailable: false,
      tokenHashBytes: null,
    };
  }

  await ensureSchema(env.DB);
  const configRow = await env.DB.prepare(
    "SELECT value FROM sync_config WHERE key = 'token_hash'"
  ).first();

  if (configRow && configRow.value) {
    return {
      initialized: true,
      dbConfigured: true,
      setupAvailable: false,
      tokenHashBytes: hexToBytes(String(configRow.value)),
    };
  }

  // Safety guard: never allow claiming a pre-populated database without SYNC_TOKEN.
  const existingFile = await env.DB.prepare(
    "SELECT 1 AS present FROM sync_files LIMIT 1"
  ).first();
  if (existingFile) {
    return {
      initialized: true,
      dbConfigured: true,
      setupAvailable: false,
      tokenHashBytes: null,
    };
  }

  return {
    initialized: false,
    dbConfigured: true,
    setupAvailable: true,
    tokenHashBytes: null,
  };
}

async function isAuthorized(request, authState) {
  if (!authState.tokenHashBytes) return false;
  const authHeader = request.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return false;
  const provided = authHeader.slice(7).trim();
  if (!provided) return false;
  const providedHash = await sha256Bytes(provided);
  return timingSafeEqualsBytes(providedHash, authState.tokenHashBytes);
}

function parseSafeFileName(pathname) {
  const raw = pathname.slice("/sync/".length);
  if (!raw || raw.includes("/")) return null;
  let decoded;
  try {
    decoded = decodeURIComponent(raw);
  } catch {
    return null;
  }
  if (!FILE_NAME_RE.test(decoded) || decoded.includes("..") || decoded.includes("\\")) return null;
  return decoded;
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const { pathname } = url;
    const isApiRoute =
      pathname === "/health" || pathname === "/sync" || pathname.startsWith("/sync/");

    // Unified single-Worker mode: serve Flutter web static assets for non-API routes.
    if (!isApiRoute) {
      if (env.ASSETS) {
        return env.ASSETS.fetch(request);
      }
      return jsonResponse({ error: "Not found" }, 404);
    }

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    if (pathname === "/health" && request.method === "GET") {
      return jsonResponse({ status: "ok", backend: "cloudflare-d1" });
    }

    // Status endpoint (open): lets a fresh client detect first-run setup without CLI steps.
    if (pathname === "/sync/status" && request.method === "GET") {
      const state = await getAuthState(env);
      return jsonResponse({
        initialized: state.initialized,
        dbConfigured: state.dbConfigured,
        setupAvailable: state.setupAvailable,
        backend: "cloudflare-d1",
      });
    }

    // One-time setup endpoint: stores only SHA-256 hash of the generated token and locks forever.
    if (pathname === "/sync/setup" && request.method === "POST") {
      if (!env.DB) {
        return jsonResponse({ error: "D1 database binding DB is not configured" }, 503);
      }
      const state = await getAuthState(env);
      if (state.initialized || !state.setupAvailable) {
        return jsonResponse({ error: "Already initialized" }, 409);
      }

      const rawText = await request.text();
      if (rawText.length > MAX_SETUP_BODY_BYTES) {
        return jsonResponse({ error: "Payload too large" }, 413);
      }
      let payload;
      try {
        payload = JSON.parse(rawText);
      } catch {
        return jsonResponse({ error: "Invalid JSON" }, 400);
      }

      const rawToken = typeof payload?.token === "string" ? payload.token.trim() : "";
      if (rawToken.length < MIN_TOKEN_LENGTH || rawToken.length > MAX_TOKEN_LENGTH) {
        return jsonResponse(
          { error: `Token must be ${MIN_TOKEN_LENGTH}-${MAX_TOKEN_LENGTH} characters` },
          400
        );
      }

      const tokenHash = bytesToHex(await sha256Bytes(rawToken));
      const result = await env.DB.prepare(
        "INSERT OR IGNORE INTO sync_config (key, value) VALUES ('token_hash', ?)"
      )
        .bind(tokenHash)
        .run();

      const changes = result?.meta?.changes ?? 0;
      if (changes === 0) {
        return jsonResponse({ error: "Already initialized" }, 409);
      }

      return jsonResponse({ ok: true, initialized: true }, 201);
    }

    if (!env.DB) {
      return jsonResponse({ error: "D1 database binding DB is not configured" }, 503);
    }

    const authState = await getAuthState(env);
    if (!(await isAuthorized(request, authState))) {
      return jsonResponse({ error: "Unauthorized" }, 401);
    }

    // LIST: GET /sync
    if (pathname === "/sync" && request.method === "GET") {
      const { results } = await env.DB.prepare(
        "SELECT name, modified_time AS modifiedTime, size FROM sync_files ORDER BY modified_time DESC"
      ).all();
      return jsonResponse(results || []);
    }

    if (pathname.startsWith("/sync/")) {
      const name = parseSafeFileName(pathname);
      if (!name) {
        return jsonResponse({ error: "Invalid sync file name" }, 400);
      }

      // DOWNLOAD: GET /sync/:name
      if (request.method === "GET") {
        const meta = await env.DB.prepare(
          "SELECT size, chunk_count, modified_time FROM sync_files WHERE name = ?"
        )
          .bind(name)
          .first();
        if (!meta) {
          return jsonResponse({ error: "Not found" }, 404);
        }

        const { results: chunks } = await env.DB.prepare(
          "SELECT idx, data FROM sync_chunks WHERE name = ? ORDER BY idx ASC"
        )
          .bind(name)
          .all();

        const out = new Uint8Array(meta.size);
        let offset = 0;
        for (const row of chunks || []) {
          const part =
            row.data instanceof Uint8Array
              ? row.data
              : new Uint8Array(row.data);
          out.set(part, offset);
          offset += part.byteLength;
        }
        if (offset !== meta.size) {
          return jsonResponse({ error: "Corrupted chunk length" }, 500);
        }

        return new Response(out, {
          status: 200,
          headers: {
            ...CORS_HEADERS,
            "Content-Type": name.endsWith(".json")
              ? "application/json; charset=utf-8"
              : "application/octet-stream",
            "Content-Length": String(meta.size),
            "X-Modified-Time": meta.modified_time,
            "Cache-Control": "no-store",
          },
        });
      }

      // UPLOAD (atomic replace): PUT /sync/:name
      if (request.method === "PUT") {
        const bodyBuf = await request.arrayBuffer();
        const bytes = new Uint8Array(bodyBuf);
        if (bytes.byteLength === 0) {
          return jsonResponse({ error: "Empty body" }, 400);
        }
        if (bytes.byteLength > MAX_UPLOAD_BYTES) {
          return jsonResponse({ error: "File too large" }, 413);
        }

        const modifiedTime = new Date().toISOString();
        const chunkCount = Math.ceil(bytes.byteLength / CHUNK_SIZE);

        const statements = [
          env.DB.prepare("DELETE FROM sync_chunks WHERE name = ?").bind(name),
          env.DB.prepare(
            "INSERT INTO sync_files (name, modified_time, size, chunk_count) VALUES (?, ?, ?, ?) " +
              "ON CONFLICT(name) DO UPDATE SET modified_time = excluded.modified_time, size = excluded.size, chunk_count = excluded.chunk_count"
          ).bind(name, modifiedTime, bytes.byteLength, chunkCount),
        ];

        for (let idx = 0; idx < chunkCount; idx++) {
          const start = idx * CHUNK_SIZE;
          const end = Math.min(start + CHUNK_SIZE, bytes.byteLength);
          const slice = bytes.slice(start, end);
          statements.push(
            env.DB.prepare(
              "INSERT INTO sync_chunks (name, idx, data) VALUES (?, ?, ?)"
            ).bind(name, idx, slice)
          );
        }

        await env.DB.batch(statements);
        return jsonResponse({
          name,
          modifiedTime,
          size: bytes.byteLength,
        });
      }

      // DELETE: DELETE /sync/:name
      if (request.method === "DELETE") {
        await env.DB.batch([
          env.DB.prepare("DELETE FROM sync_chunks WHERE name = ?").bind(name),
          env.DB.prepare("DELETE FROM sync_files WHERE name = ?").bind(name),
        ]);
        return jsonResponse({ deleted: true, name });
      }
    }

    return jsonResponse({ error: "Not found" }, 404);
  },
};
