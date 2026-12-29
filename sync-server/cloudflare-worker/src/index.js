// Vendor-agnostic 4-route SQLite blob sync API running on Cloudflare Workers + D1.
// Routes:
//   GET    /health
//   GET    /sync
//   GET    /sync/:name
//   PUT    /sync/:name
//   DELETE /sync/:name
//
// Required secret:
//   wrangler secret put SYNC_TOKEN

const CHUNK_SIZE = 512 * 1024; // 512 KB (safely under D1's 2 MB row/BLOB limit)
const MAX_UPLOAD_BYTES = 20 * 1024 * 1024; // 20 MB safety cap
const FILE_NAME_RE = /^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/;

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Access-Control-Max-Age": "86400",
};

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

async function sha256(text) {
  const buf = new TextEncoder().encode(text);
  const digest = await crypto.subtle.digest("SHA-256", buf);
  return new Uint8Array(digest);
}

async function timingSafeEqualsString(a, b) {
  const [ha, hb] = await Promise.all([sha256(a), sha256(b)]);
  let diff = 0;
  for (let i = 0; i < ha.length; i++) {
    diff |= ha[i] ^ hb[i];
  }
  return diff === 0;
}

async function isAuthorized(request, env) {
  const expected = (env.SYNC_TOKEN || "").trim();
  if (!expected) return false;
  const authHeader = request.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return false;
  const provided = authHeader.slice(7).trim();
  if (!provided) return false;
  return await timingSafeEqualsString(provided, expected);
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
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const { pathname } = url;

    if (pathname === "/health" && request.method === "GET") {
      return jsonResponse({ status: "ok", backend: "cloudflare-d1" });
    }

    if (!(await isAuthorized(request, env))) {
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
            "Content-Type": "application/octet-stream",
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
