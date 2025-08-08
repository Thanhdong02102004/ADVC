# WMS Database

Quick start with PostgreSQL.

## Setup

1. Create database:

```sh
createdb wms
```

2. Apply schema:

```sh
psql -d wms -f sql/schema_postgres.sql
```

## Notes

- The schema includes master data (products, units, categories, warehouses), documents (receipts, issues, transfers, adjustments), inventory balances with triggers, roles/users, contracts, and reporting views for dashboard counters.
- Use `post_receipt(receipt_id, actor_user_id)` and `post_issue(issue_id, actor_user_id)` to post documents into stock.