// Zero-dependency portable fallback server implementing the exact same API as cloudflare-worker/.
// Moves your Cashew sync off Cloudflare in 5 minutes: Docker, VPS, Raspberry Pi, Fly.io, Render, etc.
//
// Env vars:
//   SYNC_TOKEN  (optional) Pre-configured Bearer token; if omitted, allows one-time POST /sync/setup
//   DATA_DIR    (optional, default: ./data)
//   PORT        (optional, default: 8080)

const http = require("node:http");
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const PORT = Number(process.env.PORT || 8080);
const DATA_DIR = path.resolve(process.env.DATA_DIR || "./data");
const CONFIG_PATH = path.join(DATA_DIR, ".sync-config.json");
const SYNC_TOKEN = (process.env.SYNC_TOKEN || "").trim();
const MAX_UPLOAD_BYTES = 20 * 1024 * 1024;
const MAX_SETUP_BODY_BYTES = 4096;
const MIN_TOKEN_LENGTH = 16;
const MAX_TOKEN_LENGTH = 256;
const FILE_NAME_RE =
  /^(?:sync-[A-Za-z0-9._ ,+-]{1,120}\.sqlite|settings-[A-Za-z0-9._-]{1,64}\.json)$/;

fs.mkdirSync(DATA_DIR, { recursive: true });

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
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

function sha256Buffer(text) {
  return crypto.createHash("sha256").update(text).digest();
}

function getAuthState() {
  if (SYNC_TOKEN) {
    return {
      initialized: true,
      setupAvailable: false,
      tokenHashBuf: sha256Buffer(SYNC_TOKEN),
    };
  }

  if (fs.existsSync(CONFIG_PATH)) {
    try {
      const cfg = JSON.parse(fs.readFileSync(CONFIG_PATH, "utf8"));
      if (typeof cfg?.tokenHash === "string" && /^[0-9a-f]{64}$/i.test(cfg.tokenHash)) {
        return {
          initialized: true,
          setupAvailable: false,
          tokenHashBuf: Buffer.from(cfg.tokenHash, "hex"),
        };
      }
    } catch {
      // Fail closed on corrupt config file.
      return {
        initialized: true,
        setupAvailable: false,
        tokenHashBuf: null,
      };
    }
  }

  const hasSyncFiles = fs
    .readdirSync(DATA_DIR)
    .some((name) => FILE_NAME_RE.test(name));
  if (hasSyncFiles) {
    return {
      initialized: true,
      setupAvailable: false,
      tokenHashBuf: null,
    };
  }

  return {
    initialized: false,
    setupAvailable: true,
    tokenHashBuf: null,
  };
}

function isAuthorized(req, authState) {
  if (!authState.tokenHashBuf) return false;
  const auth = req.headers.authorization || "";
  if (!auth.startsWith("Bearer ")) return false;
  const provided = auth.slice(7).trim();
  if (!provided) return false;
  return crypto.timingSafeEqual(sha256Buffer(provided), authState.tokenHashBuf);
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

  if (pathname === "/sync/status" && req.method === "GET") {
    const state = getAuthState();
    sendJson(res, 200, {
      initialized: state.initialized,
      dbConfigured: true,
      setupAvailable: state.setupAvailable,
      backend: "portable-node",
    });
    return;
  }

  if (pathname === "/sync/setup" && req.method === "POST") {
    const state = getAuthState();
    if (state.initialized || !state.setupAvailable) {
      sendJson(res, 409, { error: "Already initialized" });
      return;
    }

    const chunks = [];
    let total = 0;
    let aborted = false;

    req.on("data", (chunk) => {
      total += chunk.length;
      if (total > MAX_SETUP_BODY_BYTES) {
        aborted = true;
        sendJson(res, 413, { error: "Payload too large" });
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });

    req.on("end", () => {
      if (aborted) return;
      let payload;
      try {
        payload = JSON.parse(Buffer.concat(chunks).toString("utf8"));
      } catch {
        sendJson(res, 400, { error: "Invalid JSON" });
        return;
      }

      const rawToken = typeof payload?.token === "string" ? payload.token.trim() : "";
      if (rawToken.length < MIN_TOKEN_LENGTH || rawToken.length > MAX_TOKEN_LENGTH) {
        sendJson(res, 400, {
          error: `Token must be ${MIN_TOKEN_LENGTH}-${MAX_TOKEN_LENGTH} characters`,
        });
        return;
      }

      const tokenHash = sha256Buffer(rawToken).toString("hex");
      try {
        // Atomic exclusive create prevents race conditions.
        fs.writeFileSync(
          CONFIG_PATH,
          JSON.stringify({ tokenHash }),
          { encoding: "utf8", flag: "wx", mode: 0o600 }
        );
      } catch (err) {
        if (err && err.code === "EEXIST") {
          sendJson(res, 409, { error: "Already initialized" });
          return;
        }
        sendJson(res, 500, { error: "Failed to persist setup" });
        return;
      }

      sendJson(res, 201, { ok: true, initialized: true });
    });
    return;
  }

  const authState = getAuthState();
  if (!isAuthorized(req, authState)) {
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
        "Content-Type": name.endsWith(".json")
          ? "application/json; charset=utf-8"
          : "application/octet-stream",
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
  const mode = SYNC_TOKEN
    ? "env SYNC_TOKEN"
    : "first-run /sync/setup (until configured)";
  console.log(`Cashew portable sync server listening on :${PORT} (data: ${DATA_DIR}, auth: ${mode})`);
});
