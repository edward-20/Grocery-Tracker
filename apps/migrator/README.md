# Migrator

The migrator is a one-shot production service. It takes a PostgreSQL advisory
lock, applies each unapplied SQL migration in order, records a SHA-256 checksum,
and exits. A successful rerun is a no-op.

Connection configuration is accepted in this order:

1. `DATABASE_URL`
2. `DB_HOST`, `DB_PORT`, `DB_DATABASE`, `DB_USER`, and `DB_PASSWORD`
3. `CONFIG_PATH`, an absolute path to the existing YAML configuration; only its
   `database` section is used.

The initial migration represents the schema and retailer seed already applied
to production. On its first run against that existing database, the migrator
recognises the five initial tables and both retailers and records migration
`0001` without executing it. A fresh database receives the complete migration.

Add later migrations as `migrations/0002_descriptive_name.sql`. Never edit a
migration after it has been released: its checksum intentionally makes that a
deployment error.
