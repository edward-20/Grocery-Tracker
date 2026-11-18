import { createHash } from "node:crypto";
import { readFile, readdir } from "node:fs/promises";
import { isAbsolute, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { Client, type ClientConfig } from "pg";
import YAML from "yaml";

const BASELINE_MIGRATION_ID = "0001";
const MIGRATION_FILE_PATTERN = /^(\d{4})_([a-z0-9][a-z0-9_-]*)\.sql$/;
const MIGRATION_LOCK_KEY = 729_184_602;

type Migration = {
  id: string;
  name: string;
  sql: string;
  checksum: string;
};

type ConfigFile = {
  database?: ClientConfig;
};

async function loadConfiguration(): Promise<ClientConfig> {
  if (process.env.DATABASE_URL) {
    return { connectionString: process.env.DATABASE_URL };
  }

  const fromEnvironment = {
    host: process.env.DB_HOST,
    port: process.env.DB_PORT ? Number(process.env.DB_PORT) : undefined,
    database: process.env.DB_DATABASE,
    user: process.env.DB_USER,
    password: process.env.DB_PASSWORD,
  };
  if (
    fromEnvironment.host ||
    fromEnvironment.database ||
    fromEnvironment.user
  ) {
    return fromEnvironment;
  }

  const configPath = process.env.CONFIG_PATH;
  if (!configPath) {
    throw new Error(
      "Set DATABASE_URL, DB_HOST/DB_DATABASE/DB_USER/DB_PASSWORD, or CONFIG_PATH",
    );
  }
  if (!isAbsolute(configPath)) {
    throw new Error(
      `CONFIG_PATH must be an absolute path; received: ${configPath}`,
    );
  }
  const config = YAML.parse(await readFile(configPath, "utf8")) as ConfigFile;
  if (
    !config.database?.host ||
    !config.database.database ||
    !config.database.user
  ) {
    throw new Error(
      `${configPath}: database.host, database.database, and database.user are required`,
    );
  }
  return config.database;
}

async function loadMigrations(): Promise<Migration[]> {
  const directory = process.env.MIGRATIONS_DIR
    ? resolve(process.env.MIGRATIONS_DIR)
    : fileURLToPath(new URL("../migrations/", import.meta.url));
  const files = (await readdir(directory)).sort();
  const migrations: Migration[] = [];

  for (const file of files) {
    const match = MIGRATION_FILE_PATTERN.exec(file);
    if (!match) continue;
    const sql = await readFile(resolve(directory, file), "utf8");
    migrations.push({
      id: match[1],
      name: match[2],
      sql,
      checksum: createHash("sha256").update(sql).digest("hex"),
    });
  }

  if (migrations.length === 0)
    throw new Error(`No migration files found in ${directory}`);
  if (new Set(migrations.map(({ id }) => id)).size !== migrations.length) {
    throw new Error("Migration IDs must be unique");
  }
  return migrations;
}

async function hasProductionBaseline(client: Client): Promise<boolean> {
  const tables = await client.query<{ schema_present: boolean }>(`
    SELECT
      to_regclass('public.retailers') IS NOT NULL
        AND to_regclass('public.categories') IS NOT NULL
        AND to_regclass('public.products') IS NOT NULL
        AND to_regclass('public.product_categories') IS NOT NULL
        AND to_regclass('public.value_at_times') IS NOT NULL AS schema_present
  `);
  if (tables.rows[0]?.schema_present !== true) return false;

  const retailers = await client.query<{ retailers_present: boolean }>(`
    SELECT EXISTS (SELECT 1 FROM retailers WHERE name = 'Woolworths')
      AND EXISTS (SELECT 1 FROM retailers WHERE name = 'Coles') AS retailers_present
  `);
  return retailers.rows[0]?.retailers_present === true;
}

async function adoptBaseline(
  client: Client,
  baseline: Migration,
): Promise<void> {
  const existing = await client.query(
    "SELECT 1 FROM schema_migrations WHERE id = $1",
    [baseline.id],
  );
  if (existing.rowCount || !(await hasProductionBaseline(client))) return;

  await client.query("BEGIN");
  try {
    await client.query(
      "INSERT INTO schema_migrations (id, name, checksum) VALUES ($1, $2, $3)",
      [baseline.id, baseline.name, baseline.checksum],
    );
    await client.query("COMMIT");
    console.log(
      `Adopted existing database as migration ${baseline.id}_${baseline.name}`,
    );
  } catch (error) {
    await client.query("ROLLBACK");
    throw error;
  }
}

async function run(): Promise<void> {
  const migrations = await loadMigrations();
  const baseline = migrations.find(({ id }) => id === BASELINE_MIGRATION_ID);
  if (!baseline)
    throw new Error(`Migration ${BASELINE_MIGRATION_ID} is required`);

  const client = new Client(await loadConfiguration());
  await client.connect();
  try {
    await client.query("SELECT pg_advisory_lock($1)", [MIGRATION_LOCK_KEY]);
    await client.query(`
      CREATE TABLE IF NOT EXISTS schema_migrations (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        checksum TEXT NOT NULL,
        applied_at TIMESTAMPTZ NOT NULL DEFAULT now()
      )
    `);
    await adoptBaseline(client, baseline);

    const applied = await client.query<{ id: string; checksum: string }>(
      "SELECT id, checksum FROM schema_migrations",
    );
    const appliedChecksums = new Map(
      applied.rows.map(({ id, checksum }) => [id, checksum]),
    );

    for (const migration of migrations) {
      const previousChecksum = appliedChecksums.get(migration.id);
      if (previousChecksum) {
        if (previousChecksum !== migration.checksum) {
          throw new Error(
            `Migration ${migration.id}_${migration.name} was changed after being applied`,
          );
        }
        console.log(`Already applied ${migration.id}_${migration.name}`);
        continue;
      }

      console.log(`Applying ${migration.id}_${migration.name}`);
      await client.query("BEGIN");
      try {
        await client.query(migration.sql);
        await client.query(
          "INSERT INTO schema_migrations (id, name, checksum) VALUES ($1, $2, $3)",
          [migration.id, migration.name, migration.checksum],
        );
        await client.query("COMMIT");
      } catch (error) {
        await client.query("ROLLBACK");
        throw error;
      }
    }
  } finally {
    await client.end();
  }
}

run().catch((error: unknown) => {
  console.error("Migration failed:", error);
  process.exitCode = 1;
});
