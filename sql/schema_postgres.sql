-- Warehouse Management System - PostgreSQL schema
-- Encoding: UTF-8
-- Safe to run on a fresh database. Re-run requires dropping objects manually.

-- =========================
-- Types
-- =========================
CREATE TYPE doc_status AS ENUM ('draft', 'confirmed', 'cancelled');
CREATE TYPE movement_doc_type AS ENUM ('receipt', 'issue', 'transfer', 'adjustment');
CREATE TYPE partner_type AS ENUM ('customer', 'supplier');
CREATE TYPE contract_status AS ENUM ('active', 'expired', 'cancelled');

-- =========================
-- Access control
-- =========================
CREATE TABLE roles (
  id            BIGSERIAL PRIMARY KEY,
  code          VARCHAR(50) UNIQUE NOT NULL,
  name          VARCHAR(100)        NOT NULL
);

CREATE TABLE users (
  id             BIGSERIAL PRIMARY KEY,
  username       VARCHAR(50)  NOT NULL UNIQUE,
  password_hash  TEXT         NOT NULL,
  full_name      VARCHAR(150),
  email          VARCHAR(150),
  phone          VARCHAR(30),
  is_active      BOOLEAN      NOT NULL DEFAULT TRUE,
  created_at     TIMESTAMPTZ  NOT NULL DEFAULT NOW()
);

CREATE TABLE user_roles (
  user_id  BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role_id  BIGINT NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
  PRIMARY KEY (user_id, role_id)
);

-- =========================
-- Master data
-- =========================
CREATE TABLE suppliers (
  id          BIGSERIAL PRIMARY KEY,
  code        VARCHAR(50) UNIQUE NOT NULL,
  name        VARCHAR(200) NOT NULL,
  address     VARCHAR(300),
  phone       VARCHAR(30),
  email       VARCHAR(150),
  tax_code    VARCHAR(50),
  note        TEXT
);

CREATE TABLE customers (
  id          BIGSERIAL PRIMARY KEY,
  code        VARCHAR(50) UNIQUE NOT NULL,
  name        VARCHAR(200) NOT NULL,
  address     VARCHAR(300),
  phone       VARCHAR(30),
  email       VARCHAR(150),
  tax_code    VARCHAR(50),
  note        TEXT
);

CREATE TABLE units (
  id     BIGSERIAL PRIMARY KEY,
  code   VARCHAR(30) UNIQUE NOT NULL,
  name   VARCHAR(100)       NOT NULL
);

CREATE TABLE categories (
  id          BIGSERIAL PRIMARY KEY,
  code        VARCHAR(50) UNIQUE NOT NULL,
  name        VARCHAR(150)      NOT NULL,
  parent_id   BIGINT REFERENCES categories(id) ON DELETE SET NULL
);

CREATE TABLE products (
  id                BIGSERIAL PRIMARY KEY,
  sku               VARCHAR(60)  UNIQUE NOT NULL,
  name              VARCHAR(200) NOT NULL,
  barcode           VARCHAR(60),
  category_id       BIGINT REFERENCES categories(id) ON DELETE SET NULL,
  unit_id           BIGINT REFERENCES units(id)       ON DELETE RESTRICT,
  min_stock_level   NUMERIC(18,3) NOT NULL DEFAULT 0,
  is_active         BOOLEAN       NOT NULL DEFAULT TRUE,
  created_at        TIMESTAMPTZ   NOT NULL DEFAULT NOW()
);

CREATE TABLE warehouses (
  id       BIGSERIAL PRIMARY KEY,
  code     VARCHAR(50) UNIQUE NOT NULL,
  name     VARCHAR(200)       NOT NULL,
  address  VARCHAR(300)
);

CREATE TABLE locations (
  id            BIGSERIAL PRIMARY KEY,
  warehouse_id  BIGINT NOT NULL REFERENCES warehouses(id) ON DELETE CASCADE,
  code          VARCHAR(60) NOT NULL,
  name          VARCHAR(200),
  UNIQUE (warehouse_id, code)
);

-- =========================
-- Inventory
-- =========================
CREATE TABLE inventory_balances (
  id              BIGSERIAL PRIMARY KEY,
  product_id      BIGINT NOT NULL REFERENCES products(id)   ON DELETE CASCADE,
  location_id     BIGINT NOT NULL REFERENCES locations(id)  ON DELETE CASCADE,
  quantity        NUMERIC(18,3) NOT NULL DEFAULT 0,
  locked_quantity NUMERIC(18,3) NOT NULL DEFAULT 0,
  updated_at      TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  UNIQUE (product_id, location_id)
);

CREATE TABLE inventory_movements (
  id              BIGSERIAL PRIMARY KEY,
  movement_time   TIMESTAMPTZ   NOT NULL DEFAULT NOW(),
  product_id      BIGINT        NOT NULL REFERENCES products(id)  ON DELETE CASCADE,
  location_id     BIGINT        NOT NULL REFERENCES locations(id) ON DELETE CASCADE,
  quantity_change NUMERIC(18,3) NOT NULL,
  doc_type        movement_doc_type NOT NULL,
  doc_id          BIGINT        NOT NULL,
  line_id         BIGINT        NOT NULL,
  created_by      BIGINT REFERENCES users(id) ON DELETE SET NULL,
  note            TEXT,
  UNIQUE (doc_type, line_id)
);

-- Maintain balances on movement insert
CREATE OR REPLACE FUNCTION apply_inventory_movement() RETURNS TRIGGER AS $$
BEGIN
  LOOP
    UPDATE inventory_balances
       SET quantity = quantity + NEW.quantity_change,
           updated_at = NOW()
     WHERE product_id = NEW.product_id AND location_id = NEW.location_id;
    IF FOUND THEN
      RETURN NEW;
    END IF;
    BEGIN
      INSERT INTO inventory_balances (product_id, location_id, quantity)
      VALUES (NEW.product_id, NEW.location_id, NEW.quantity_change);
      RETURN NEW;
    EXCEPTION WHEN unique_violation THEN
      -- Someone inserted concurrently, retry the UPDATE
    END;
  END LOOP;
END;$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_apply_inventory_movement
AFTER INSERT ON inventory_movements
FOR EACH ROW EXECUTE FUNCTION apply_inventory_movement();

-- =========================
-- Documents
-- =========================
CREATE TABLE receipts (
  id            BIGSERIAL PRIMARY KEY,
  code          VARCHAR(50) UNIQUE NOT NULL,
  supplier_id   BIGINT REFERENCES suppliers(id)  ON DELETE SET NULL,
  warehouse_id  BIGINT NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  doc_date      DATE        NOT NULL DEFAULT CURRENT_DATE,
  status        doc_status  NOT NULL DEFAULT 'draft',
  created_by    BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  note          TEXT
);

CREATE TABLE receipt_lines (
  id            BIGSERIAL PRIMARY KEY,
  receipt_id    BIGINT NOT NULL REFERENCES receipts(id) ON DELETE CASCADE,
  product_id    BIGINT NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  location_id   BIGINT NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  quantity      NUMERIC(18,3) NOT NULL CHECK (quantity > 0),
  unit_price    NUMERIC(18,2) NOT NULL DEFAULT 0,
  batch_no      VARCHAR(80),
  expiry_date   DATE
);

CREATE TABLE issues (
  id            BIGSERIAL PRIMARY KEY,
  code          VARCHAR(50) UNIQUE NOT NULL,
  customer_id   BIGINT REFERENCES customers(id) ON DELETE SET NULL,
  warehouse_id  BIGINT NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  doc_date      DATE        NOT NULL DEFAULT CURRENT_DATE,
  status        doc_status  NOT NULL DEFAULT 'draft',
  created_by    BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  note          TEXT
);

CREATE TABLE issue_lines (
  id            BIGSERIAL PRIMARY KEY,
  issue_id      BIGINT NOT NULL REFERENCES issues(id) ON DELETE CASCADE,
  product_id    BIGINT NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  location_id   BIGINT NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  quantity      NUMERIC(18,3) NOT NULL CHECK (quantity > 0),
  unit_price    NUMERIC(18,2) NOT NULL DEFAULT 0
);

-- Optional: simple transfer and adjustment documents
CREATE TABLE adjustments (
  id            BIGSERIAL PRIMARY KEY,
  code          VARCHAR(50) UNIQUE NOT NULL,
  warehouse_id  BIGINT NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  doc_date      DATE        NOT NULL DEFAULT CURRENT_DATE,
  status        doc_status  NOT NULL DEFAULT 'draft',
  created_by    BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  note          TEXT
);

CREATE TABLE adjustment_lines (
  id            BIGSERIAL PRIMARY KEY,
  adjustment_id BIGINT NOT NULL REFERENCES adjustments(id) ON DELETE CASCADE,
  product_id    BIGINT NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  location_id   BIGINT NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  quantity_change NUMERIC(18,3) NOT NULL -- can be + or -
);

CREATE TABLE transfers (
  id            BIGSERIAL PRIMARY KEY,
  code          VARCHAR(50) UNIQUE NOT NULL,
  from_warehouse_id BIGINT NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  to_warehouse_id   BIGINT NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  doc_date      DATE        NOT NULL DEFAULT CURRENT_DATE,
  status        doc_status  NOT NULL DEFAULT 'draft',
  created_by    BIGINT REFERENCES users(id) ON DELETE SET NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  note          TEXT
);

CREATE TABLE transfer_lines (
  id            BIGSERIAL PRIMARY KEY,
  transfer_id   BIGINT NOT NULL REFERENCES transfers(id) ON DELETE CASCADE,
  product_id    BIGINT NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  from_location_id BIGINT NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  to_location_id   BIGINT NOT NULL REFERENCES locations(id) ON DELETE RESTRICT,
  quantity      NUMERIC(18,3) NOT NULL CHECK (quantity > 0)
);

-- =========================
-- Contracts (Hợp đồng)
-- =========================
CREATE TABLE contracts (
  id            BIGSERIAL PRIMARY KEY,
  code          VARCHAR(50) UNIQUE NOT NULL,
  partner_kind  partner_type NOT NULL,
  partner_id    BIGINT       NOT NULL,
  start_date    DATE         NOT NULL,
  end_date      DATE         NOT NULL,
  status        contract_status NOT NULL DEFAULT 'active',
  warn_before_days INTEGER NOT NULL DEFAULT 30,
  note          TEXT
);

-- =========================
-- Posting helpers (optional procedures)
-- =========================
-- For simplicity, posting a document to inventory generates movements per line.
-- These functions do not enforce advanced validations; extend as needed.

CREATE OR REPLACE FUNCTION post_receipt(p_receipt_id BIGINT, p_actor_id BIGINT)
RETURNS VOID AS $$
DECLARE
  r receipts%ROWTYPE;
  l RECORD;
BEGIN
  SELECT * INTO r FROM receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Receipt % not found', p_receipt_id; END IF;
  IF r.status <> 'draft' THEN RAISE EXCEPTION 'Receipt % is not in draft', p_receipt_id; END IF;

  FOR l IN SELECT * FROM receipt_lines WHERE receipt_id = p_receipt_id LOOP
    INSERT INTO inventory_movements (product_id, location_id, quantity_change, doc_type, doc_id, line_id, created_by)
    VALUES (l.product_id, l.location_id, l.quantity, 'receipt', p_receipt_id, l.id, p_actor_id);
  END LOOP;

  UPDATE receipts SET status = 'confirmed' WHERE id = p_receipt_id;
END; $$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION post_issue(p_issue_id BIGINT, p_actor_id BIGINT)
RETURNS VOID AS $$
DECLARE
  r issues%ROWTYPE;
  l RECORD;
BEGIN
  SELECT * INTO r FROM issues WHERE id = p_issue_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Issue % not found', p_issue_id; END IF;
  IF r.status <> 'draft' THEN RAISE EXCEPTION 'Issue % is not in draft', p_issue_id; END IF;

  FOR l IN SELECT * FROM issue_lines WHERE issue_id = p_issue_id LOOP
    INSERT INTO inventory_movements (product_id, location_id, quantity_change, doc_type, doc_id, line_id, created_by)
    VALUES (l.product_id, l.location_id, -l.quantity, 'issue', p_issue_id, l.id, p_actor_id);
  END LOOP;

  UPDATE issues SET status = 'confirmed' WHERE id = p_issue_id;
END; $$ LANGUAGE plpgsql;

-- =========================
-- Views for dashboard & reporting
-- =========================
-- Tổng số sản phẩm đang hoạt động
CREATE OR REPLACE VIEW vw_total_active_products AS
SELECT COUNT(*)::BIGINT AS total_active_products
FROM products p
WHERE p.is_active = TRUE;

-- Tồn kho tổng theo sản phẩm
CREATE OR REPLACE VIEW vw_stock_by_product AS
SELECT
  p.id AS product_id,
  p.sku,
  p.name,
  SUM(b.quantity) AS total_quantity
FROM products p
LEFT JOIN inventory_balances b ON b.product_id = p.id
GROUP BY p.id, p.sku, p.name;

-- Hàng sắp hết: tổng tồn < min_stock_level
CREATE OR REPLACE VIEW vw_low_stock AS
SELECT
  sp.product_id,
  sp.sku,
  sp.name,
  sp.total_quantity,
  pr.min_stock_level,
  GREATEST(pr.min_stock_level - COALESCE(sp.total_quantity, 0), 0) AS shortage
FROM vw_stock_by_product sp
JOIN products pr ON pr.id = sp.product_id
WHERE COALESCE(sp.total_quantity, 0) < pr.min_stock_level;

-- Phiếu nhập hôm nay (đã xác nhận)
CREATE OR REPLACE VIEW vw_receipts_today AS
SELECT COUNT(*)::BIGINT AS receipts_today
FROM receipts r
WHERE r.status = 'confirmed' AND r.doc_date = CURRENT_DATE;

-- Phiếu xuất hôm nay (đã xác nhận)
CREATE OR REPLACE VIEW vw_issues_today AS
SELECT COUNT(*)::BIGINT AS issues_today
FROM issues i
WHERE i.status = 'confirmed' AND i.doc_date = CURRENT_DATE;

-- Hợp đồng sắp hết hạn (trong N ngày, tính mặc định warn_before_days)
CREATE OR REPLACE VIEW vw_contracts_expiring AS
SELECT
  c.id,
  c.code,
  c.partner_kind,
  c.partner_id,
  c.end_date,
  (c.end_date - CURRENT_DATE) AS days_to_expire
FROM contracts c
WHERE c.status = 'active' AND (c.end_date - CURRENT_DATE) <= c.warn_before_days;

-- =========================
-- Helpful indexes
-- =========================
CREATE INDEX idx_products_category ON products(category_id);
CREATE INDEX idx_products_unit ON products(unit_id);
CREATE INDEX idx_locations_warehouse ON locations(warehouse_id);
CREATE INDEX idx_balances_product ON inventory_balances(product_id);
CREATE INDEX idx_balances_location ON inventory_balances(location_id);
CREATE INDEX idx_movements_product ON inventory_movements(product_id);
CREATE INDEX idx_movements_location ON inventory_movements(location_id);
CREATE INDEX idx_movements_time ON inventory_movements(movement_time);
CREATE INDEX idx_receipts_date_status ON receipts(doc_date, status);
CREATE INDEX idx_issues_date_status   ON issues(doc_date, status);

-- End of schema