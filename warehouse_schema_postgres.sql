-- Warehouse Management System (PostgreSQL)
-- Execute with: psql -f warehouse_schema_postgres.sql

begin;

-- Clean slate (optional in dev)
drop schema if exists wms cascade;
create schema wms;
set search_path to wms;

-- =============================
-- Reference & security entities
-- =============================
create table roles (
  role_id serial primary key,
  role_name text unique not null
);

create table app_users (
  user_id serial primary key,
  username text unique not null,
  password_hash text not null,
  full_name text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table user_roles (
  user_id int not null references app_users(user_id) on delete cascade,
  role_id int not null references roles(role_id) on delete cascade,
  primary key (user_id, role_id)
);

-- =============================
-- Master data
-- =============================
create table units (
  unit_id serial primary key,
  unit_code text unique not null,
  unit_name text not null
);

create table categories (
  category_id serial primary key,
  category_code text unique not null,
  category_name text not null
);

create table suppliers (
  supplier_id serial primary key,
  supplier_code text unique not null,
  supplier_name text not null
);

create table customers (
  customer_id serial primary key,
  customer_code text unique not null,
  customer_name text not null
);

create table warehouses (
  warehouse_id serial primary key,
  warehouse_code text unique not null,
  warehouse_name text not null
);

create table locations (
  location_id serial primary key,
  warehouse_id int not null references warehouses(warehouse_id),
  location_code text not null,
  location_name text not null,
  unique (warehouse_id, location_code)
);

create table products (
  product_id serial primary key,
  sku text unique not null,
  product_name text not null,
  category_id int references categories(category_id),
  unit_id int references units(unit_id),
  reorder_level numeric(18,3) not null default 0,
  expiry_required boolean not null default false
);

create table lots (
  lot_id serial primary key,
  product_id int not null references products(product_id),
  supplier_id int references suppliers(supplier_id),
  lot_no text not null,
  mfg_date date,
  exp_date date,
  unique (product_id, lot_no)
);

-- =============================
-- Inbound (receipts)
-- =============================
create table receipts (
  receipt_id serial primary key,
  receipt_code text unique not null,
  warehouse_id int not null references warehouses(warehouse_id),
  supplier_id int references suppliers(supplier_id),
  receipt_date date not null,
  status text not null check (status in ('DRAFT','POSTED','CANCELLED')),
  created_by int references app_users(user_id),
  created_at timestamptz not null default now()
);

create table receipt_lines (
  receipt_line_id serial primary key,
  receipt_id int not null references receipts(receipt_id) on delete cascade,
  product_id int not null references products(product_id),
  lot_id int references lots(lot_id),
  location_id int references locations(location_id),
  quantity numeric(18,3) not null check (quantity >= 0),
  unit_price numeric(18,2) not null default 0
);

-- =============================
-- Outbound (issues)
-- =============================
create table issues (
  issue_id serial primary key,
  issue_code text unique not null,
  warehouse_id int not null references warehouses(warehouse_id),
  customer_id int references customers(customer_id),
  issue_date date not null,
  status text not null check (status in ('DRAFT','POSTED','CANCELLED')),
  created_by int references app_users(user_id),
  created_at timestamptz not null default now()
);

create table issue_lines (
  issue_line_id serial primary key,
  issue_id int not null references issues(issue_id) on delete cascade,
  product_id int not null references products(product_id),
  lot_id int references lots(lot_id),
  location_id int references locations(location_id),
  quantity numeric(18,3) not null check (quantity >= 0),
  unit_price numeric(18,2) not null default 0
);

-- =============================
-- Contracts
-- =============================
create table contracts (
  contract_id serial primary key,
  contract_code text unique not null,
  partner_type text not null check (partner_type in ('CUSTOMER','SUPPLIER')),
  partner_id int not null,
  start_date date not null,
  end_date date not null,
  status text not null check (status in ('ACTIVE','INACTIVE','CANCELLED'))
);

-- =============================
-- Inventory view
-- =============================
create or replace view v_inventory_onhand as
select
  coalesce(rl.product_id, il.product_id) as product_id,
  coalesce(rl.location_id, il.location_id) as location_id,
  coalesce(rl.lot_id, il.lot_id) as lot_id,
  sum(coalesce(rl.quantity,0)) - sum(coalesce(il.quantity,0)) as onhand_qty
from
  (select r.warehouse_id, rl.product_id, rl.location_id, rl.lot_id, rl.quantity
   from receipts r
   join receipt_lines rl on rl.receipt_id = r.receipt_id
   where r.status = 'POSTED') rl
full join
  (select i.warehouse_id, il.product_id, il.location_id, il.lot_id, il.quantity
   from issues i
   join issue_lines il on il.issue_id = i.issue_id
   where i.status = 'POSTED') il
on rl.product_id = il.product_id
and rl.location_id = il.location_id
and coalesce(rl.lot_id, -1) = coalesce(il.lot_id, -1)
group by 1,2,3
having sum(coalesce(rl.quantity,0)) - sum(coalesce(il.quantity,0)) <> 0;

-- =============================
-- Indexes
-- =============================
create index idx_receipts_date_status on receipts(receipt_date, status);
create index idx_issues_date_status on issues(issue_date, status);
create index idx_lots_exp on lots(exp_date);
create index idx_products_reorder on products(reorder_level);
create index idx_vinv_product on v_inventory_onhand(product_id);

-- =============================
-- Minimal seed data
-- =============================
insert into roles(role_name) values ('ADMIN'), ('OPERATOR') on conflict do nothing;

insert into app_users(username, password_hash, full_name)
values ('admin', '$2y$10$examplehashreplace', 'System Admin')
on conflict do nothing;

insert into user_roles(user_id, role_id)
select u.user_id, r.role_id
from app_users u, roles r
where u.username = 'admin' and r.role_name = 'ADMIN'
on conflict do nothing;

insert into units(unit_code, unit_name) values
  ('PCS','Piece'), ('BOX','Box')
on conflict do nothing;

insert into categories(category_code, category_name) values
  ('ELEC','Electronics'), ('FMCG','Fast Moving Consumer Goods')
on conflict do nothing;

insert into suppliers(supplier_code, supplier_name) values
  ('SUP1','Alpha Supplier'), ('SUP2','Beta Supplier')
on conflict do nothing;

insert into customers(customer_code, customer_name) values
  ('CUS1','Acme Retail'), ('CUS2','Global Mart')
on conflict do nothing;

insert into warehouses(warehouse_code, warehouse_name) values
  ('WH1','Main Warehouse'), ('WH2','Overflow Warehouse')
on conflict do nothing;

insert into locations(warehouse_id, location_code, location_name)
select w.warehouse_id, c.code, c.name
from warehouses w
cross join (values ('A01','Aisle A01'), ('A02','Aisle A02')) as c(code,name)
where w.warehouse_code = 'WH1'
on conflict do nothing;

insert into products(sku, product_name, category_id, unit_id, reorder_level, expiry_required)
select 'SKU-001','USB Cable', c.category_id, u.unit_id, 100, false
from categories c, units u
where c.category_code='ELEC' and u.unit_code='PCS'
on conflict do nothing;

insert into products(sku, product_name, category_id, unit_id, reorder_level, expiry_required)
select 'SKU-002','Milk 1L', c.category_id, u.unit_id, 50, true
from categories c, units u
where c.category_code='FMCG' and u.unit_code='PCS'
on conflict do nothing;

-- Example lot for SKU-002
delete from lots where lot_no = 'L-0001' and product_id in (select product_id from products where sku='SKU-002');
insert into lots(product_id, supplier_id, lot_no, mfg_date, exp_date)
select p.product_id, s.supplier_id, 'L-0001', current_date - 10, current_date + 50
from products p, suppliers s
where p.sku='SKU-002' and s.supplier_code='SUP1';

-- Posted receipt with lines
insert into receipts(receipt_code, warehouse_id, supplier_id, receipt_date, status, created_by)
select 'RCPT-0001', w.warehouse_id, s.supplier_id, current_date, 'POSTED', u.user_id
from warehouses w, suppliers s, app_users u
where w.warehouse_code='WH1' and s.supplier_code='SUP1' and u.username='admin';

insert into receipt_lines(receipt_id, product_id, lot_id, location_id, quantity, unit_price)
select r.receipt_id, p1.product_id, l.lot_id, loc.location_id, 500, 2.50
from receipts r
join products p1 on p1.sku='SKU-002'
join lots l on l.product_id = p1.product_id and l.lot_no='L-0001'
join locations loc on loc.location_code='A01'
where r.receipt_code='RCPT-0001';

insert into receipt_lines(receipt_id, product_id, lot_id, location_id, quantity, unit_price)
select r.receipt_id, p2.product_id, null, loc.location_id, 800, 1.20
from receipts r
join products p2 on p2.sku='SKU-001'
join locations loc on loc.location_code='A02'
where r.receipt_code='RCPT-0001';

commit;