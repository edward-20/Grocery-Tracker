-- This is the production migration equivalent of the original schema.sql
-- followed by seedRetailers.sql. The migrator wraps every file in a transaction.
CREATE EXTENSION IF NOT EXISTS timescaledb;

CREATE TYPE unit_of_measurement AS ENUM (
  'Each', 'Kg', 'g', 'L', 'mL', 'SS', 'sheets', 'm', 'kgM'
);

CREATE TABLE retailers (
  id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  url TEXT NOT NULL UNIQUE
);

CREATE TABLE categories (
  retailer_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  retailer_designated_category_id TEXT NOT NULL,
  name TEXT NOT NULL,
  FOREIGN KEY (retailer_id) REFERENCES retailers(id),
  UNIQUE (retailer_id, path)
);

CREATE TABLE products (
  retailer_id INTEGER NOT NULL,
  retailer_product_id TEXT NOT NULL,
  UNIQUE (retailer_id, retailer_product_id),
  id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  cross_retailer_id TEXT,
  gtin_format INTEGER,
  name TEXT NOT NULL,
  brand TEXT,
  path TEXT NOT NULL,
  description TEXT NOT NULL,
  image_url TEXT,
  CHECK ((cross_retailer_id IS NOT NULL AND gtin_format IS NOT NULL) OR (cross_retailer_id IS NULL AND gtin_format IS NULL))
);

CREATE TABLE product_categories (
  product_id INTEGER NOT NULL,
  category_id INTEGER NOT NULL,
  FOREIGN KEY (product_id) REFERENCES products(id),
  FOREIGN KEY (category_id) REFERENCES categories(id),
  UNIQUE (product_id, category_id)
);

CREATE TABLE value_at_times (
  product_id INTEGER NOT NULL,
  time TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (product_id, time),
  unit_price NUMERIC(8, 2),
  unit_price_quantity NUMERIC(8, 2),
  unit_price_unit_of_measurement unit_of_measurement,
  size TEXT NOT NULL,
  price NUMERIC(8, 2) NOT NULL,
  FOREIGN KEY (product_id) REFERENCES products(id),
  UNIQUE (product_id, time),
  CHECK (
    (unit_price IS NULL AND unit_price_quantity IS NULL AND unit_price_unit_of_measurement IS NULL)
    OR (unit_price IS NOT NULL AND unit_price_quantity IS NOT NULL AND unit_price_unit_of_measurement IS NOT NULL)
  )
);

SELECT create_hypertable('value_at_times', 'time');

INSERT INTO retailers (name, url) VALUES
  ('Woolworths', 'https://www.woolworths.com.au'),
  ('Coles', 'https://www.coles.com.au');
