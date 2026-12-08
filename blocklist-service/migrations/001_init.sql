-- Initial schema (was init.sql, run by the Postgres image when the DB lived in
-- docker-compose). Applied by infra/scripts/db-migrate.sh.
-- Never edit an applied migration: add 002_..., 003_... instead.
CREATE TABLE IF NOT EXISTS blocklist_records (
    id SERIAL PRIMARY KEY,
    ip_address VARCHAR(45) NOT NULL,
    path VARCHAR(255) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
