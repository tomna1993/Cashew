// Zero-dependency portable fallback server implementing the exact same API as cloudflare-worker/.
// Moves your Cashew sync off Cloudflare in 5 minutes: Docker, VPS, Raspberry Pi, Fly.io, Render, etc.
//
// Env vars:
//   SYNC_TOKEN  (required) Bearer token
//   DATA_DIR    (optional, default: ./data)
//   PORT        (optional, default: 8080)

const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const PORT = Number(process.env.PORT || 8080);
const DATA_DIR = path.resolve(process.env.DATA_DIR || "./data");
const SYNC_TOKEN = (process.env.SYNC_TOKEN || "").trim();
const MAX_UPLOAD_BYTES = 20 * 1024 * 1024;
const FILE_NAME_RE = /^sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite$/;

if (!SYNC_TOKEN) {
  console.error("ERROR: SYNC_TOKEN environment variable is required.");
  process.exit(1);
}

fs.mkdirSync(DATA_DIR, { recursive: true });

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Authorization, Content-Type",
  "Access-Control-Max-Age": "86400",
};

function sendJson(res, status, payload) {
  const body = JSON.stringify(payload);
  res.writeHead(status, {
    ...CORS_HEADERS,
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
  });
  res.end(body);
}

function isAuthorized(req) {
  const auth = req.headers.authorization || "";
  if (!auth.startsWith("Bearer ")) return false;
  const provided = auth.slice(7).trim();
  const ha = crypto.createHash("sha256").update(provided).digest();
  const hb = crypto.createHash("sha256").update(SYNC_TOKEN).digest();
  return crypto.timingSafeEqual(ha, hb);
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

const server = http.createServer((req, res) => {
  if (req.method === "OPTIONS") {
    res.writeHead(204, CORS_HEADERS);
    res.end();
    return;
  }

  const url = new URL(req.url || "/", `http://${req.headers.host || "localhost"}`);
  const { pathname } = url;

  if (pathname === "/health" && req.method === "GET") {
    sendJson(res, 200, { status: "ok", backend: "portable-node" });
    return;
  }

  if (!isAuthorized(req)) {
    sendJson(res, 401, { error: "Unauthorized" });
    return;
  }

  if (pathname === "/sync" && req.method === "GET") {
    const entries = fs
      .readdirSync(DATA_DIR)
      .filter((name) => FILE_NAME_RE.test(name))
      .map((name) => {
        const stat = fs.statSync(path.join(DATA_DIR, name));
        return {
          name,
          modifiedTime: stat.mtime.toISOString(),
          size: stat.size,
        };
      })
      .sort((a, b) => b.modifiedTime.localeCompare(a.modifiedTime));
    sendJson(res, 200, entries);
    return;
  }

  if (pathname.startsWith("/sync/")) {
    const name = parseSafeFileName(pathname);
    if (!name) {
      sendJson(res, 400, { error: "Invalid sync file name" });
      return;
    }
    const targetPath = path.join(DATA_DIR, name);

    if (req.method === "GET") {
      if (!fs.existsSync(targetPath)) {
        sendJson(res, 404, { error: "Not found" });
        return;
      }
      const stat = fs.statSync(targetPath);
      const data = fs.readFileSync(targetPath);
      res.writeHead(200, {
        ...CORS_HEADERS,
        "Content-Type": "application/octet-stream",
        "Content-Length": String(data.length),
        "X-Modified-Time": stat.mtime.toISOString(),
        "Cache-Control": "no-store",
      });
      res.end(data);
      return;
    }

    if (req.method === "PUT") {
      const chunks = [];
      let total = 0;
      let aborted = false;

      req.on("data", (chunk) => {
        total += chunk.length;
        if (total > MAX_UPLOAD_BYTES) {
          aborted = true;
          sendJson(res, 413, { error: "File too large" });
          req.destroy();
          return;
        }
        chunks.push(chunk);
      });

      req.on("end", () => {
        if (aborted) return;
        if (total === 0) {
          sendJson(res, 400, { error: "Empty body" });
          return;
        }
        const buf = Buffer.concat(chunks);
        const tmpPath = `${targetPath}.tmp-${process.pid}-${Date.now()}`;
        fs.writeFileSync(tmpPath, buf);
        fs.renameSync(tmpPath, targetPath); // atomic replace
        const stat = fs.statSync(targetPath);
        sendJson(res, 200, {
          name,
          modifiedTime: stat.mtime.toISOString(),
          size: stat.size,
        });
      });
      return;
    }

    if (req.method === "DELETE") {
      if (fs.existsSync(targetPath)) fs.unlinkSync(targetPath);
      sendJson(res, 200, { deleted: true, name });
      return;
    }
  }

  sendJson(res, 404, { error: "Not found" });
});

server.listen(PORT, () => {
  console.log(`Cashew portable sync server listening on :${PORT} (data: ${DATA_DIR})`);
});
