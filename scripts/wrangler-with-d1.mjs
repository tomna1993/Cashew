// Runs `wrangler preview` or `wrangler deploy` with a resolved D1 database_id
// without committing personal database IDs to Git.
//
// Usage:
//   node scripts/wrangler-with-d1.mjs preview
//   node scripts/wrangler-with-d1.mjs deploy
//
// Optional environment variables (skip API lookup/create when set):
//   D1_DATABASE_ID           -> top-level DB binding (default db name: cashew-sync-db)
//   D1_PREVIEW_DATABASE_ID   -> previews.DB binding  (default db name: cashew-sync-db-dev)
//   D1_DATABASE_NAME         -> override production DB name
//   D1_PREVIEW_DATABASE_NAME -> override preview DB name

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const UUID_RE = /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i;
const mode = process.argv[2];
if (mode !== "preview" && mode !== "deploy") {
  console.error("Usage: node scripts/wrangler-with-d1.mjs <preview|deploy>");
  process.exit(1);
}

const repoRoot = path.resolve(__dirname, "..");
const configPath = path.join(repoRoot, "wrangler.jsonc");
const rawConfig = fs.readFileSync(configPath, "utf8");
const config = JSON.parse(rawConfig);

const prodDbName = (
  process.env.D1_DATABASE_NAME ||
  config.d1_databases?.[0]?.database_name ||
  "cashew-sync-db"
).trim();
const previewDbName = (
  process.env.D1_PREVIEW_DATABASE_NAME ||
  config.previews?.d1_databases?.[0]?.database_name ||
  `${prodDbName}-dev`
).trim();

function runWrangler(args, capture = false) {
  return spawnSync("npx", ["wrangler", ...args], {
    cwd: repoRoot,
    encoding: "utf8",
    stdio: capture ? ["ignore", "pipe", "pipe"] : "inherit",
    shell: process.platform === "win32",
  });
}

function findDatabaseId(dbName) {
  const res = runWrangler(["d1", "list", "--json"], true);
  if (res.status !== 0) {
    console.error("Could not list D1 databases:", (res.stderr || res.stdout || "").trim());
    return null;
  }
  const text = (res.stdout || "").trim();
  const start = text.indexOf("[");
  if (start === -1) return null;
  try {
    const list = JSON.parse(text.slice(start));
    const match = list.find((db) => db && db.name === dbName && db.uuid);
    return match ? String(match.uuid) : null;
  } catch (err) {
    console.error("Failed to parse wrangler d1 list JSON:", err.message);
    return null;
  }
}

function ensureDatabaseId(dbName, envVarName) {
  const fromEnv = (process.env[envVarName] || "").trim();
  if (fromEnv) {
    console.log(`Using ${envVarName} from environment for D1 database "${dbName}".`);
    return fromEnv;
  }

  console.log(`Looking up D1 database "${dbName}"...`);
  const existing = findDatabaseId(dbName);
  if (existing) {
    console.log(`Found existing D1 database "${dbName}".`);
    return existing;
  }

  console.log(`Creating D1 database "${dbName}"...`);
  const created = runWrangler(["d1", "create", dbName], true);
  if (created.status !== 0) {
    const detail = (created.stderr || created.stdout || "").trim();
    console.error(
      `Failed to auto-create D1 database "${dbName}".\n` +
        `Either grant D1 Edit permission to your Cloudflare Workers Builds token, ` +
        `or create "${dbName}" manually and set ${envVarName} in Build Variables.\n` +
        (detail ? `Details: ${detail}` : "")
    );
    return null;
  }

  const combined = `${created.stdout || ""}\n${created.stderr || ""}`;
  const match = combined.match(UUID_RE);
  if (match) return match[0];

  return findDatabaseId(dbName);
}

const isPreview = mode === "preview";
const targetDbName = isPreview ? previewDbName : prodDbName;
const targetEnvVar = isPreview ? "D1_PREVIEW_DATABASE_ID" : "D1_DATABASE_ID";
const databaseId = ensureDatabaseId(targetDbName, targetEnvVar);

if (!databaseId) {
  process.exit(1);
}

// Resolve paths to absolute so the temporary config file works from os.tmpdir().
if (config.main) {
  config.main = path.resolve(repoRoot, config.main);
}
if (config.assets?.directory) {
  config.assets.directory = path.resolve(repoRoot, config.assets.directory);
}

if (isPreview) {
  config.previews = {
    ...(config.previews || {}),
    d1_databases: [
      {
        binding: "DB",
        database_name: previewDbName,
        database_id: databaseId,
      },
    ],
  };
} else {
  config.d1_databases = [
    {
      binding: "DB",
      database_name: prodDbName,
      database_id: databaseId,
    },
  ];
}

const tmpConfigPath = path.join(
  os.tmpdir(),
  `cashew-wrangler-${mode}-${process.pid}-${Date.now()}.json`
);

try {
  fs.writeFileSync(tmpConfigPath, JSON.stringify(config, null, 2), "utf8");
  console.log(`Running npx wrangler ${mode} with D1 database "${targetDbName}"...`);
  const result = runWrangler([mode, "--config", tmpConfigPath], false);
  process.exit(result.status ?? 1);
} finally {
  fs.rmSync(tmpConfigPath, { force: true });
}
