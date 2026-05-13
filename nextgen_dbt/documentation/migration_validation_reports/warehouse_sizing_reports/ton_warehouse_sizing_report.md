# Warehouse Sizing Analysis: TON

**Provider:** ton-index (via `LANDING_DATABASE.PROD_LANDING.RAW_TON_*_AVRO`)
**Fact Types:** blocks (derived), transactions, token_transfers (jetton events), native_transfers (derived from tx-fee flows)
**Date:** 2026-04-24
**Ticket:** ART-7552

## Source Row Counts (as of 2026-04-23)

| Fact Type | Source Table | Row Count | Daily Ingest |
|-----------|-------------|-----------|--------------|
| transactions | `LANDING_DATABASE.PROD_LANDING.RAW_TON_TRANSACTIONS_AVRO` | 3.30B | ~2.2M/day |
| token_transfers (jetton events) | `LANDING_DATABASE.PROD_LANDING.RAW_TON_JETTON_EVENTS_AVRO` | 780M | ~130K/day |
| blocks | derived from RAW_TON_TRANSACTIONS_AVRO | N/A | |
| native_transfers | derived from transactions fee flows (forward-ton-amount / gas) | N/A | |

## Sizing Rationale

Both source tables are **single-column VARIANT blobs** (schema is `(AVRO_RAW VARIANT)`). AVRO variant field extraction for ~25 fields over 3.3B rows is expensive: similar-scale EVM chains (celo 1.2B txns at `transactions`) land at `SMALL/XL` for incremental/burst. At 3.3B rows TON transactions is ~3x larger, and the variant-extract overhead is worse than parquet-native typed columns.

**Recommended sizing — mirrors Solana pattern** (NEXTGEN_SOLANA_{SMALL,LARGE,XL,2XL}) because TON sits in similar scale-per-row territory and requires similar large-blob extraction:

| Warehouse | Size | Use |
|-----------|------|-----|
| `NEXTGEN_TON_SMALL` | Small | Reserved for future low-volume bronze models (token_transfers — 130K/day). Used via `snowflake_warehouse='NEXTGEN_TON_SMALL'` + lower arg of `dynamic_warehouse_prehook`. |
| `NEXTGEN_TON_LARGE` | Large | Default for incremental runs on bronze models with moderate scan volume (bronze_ton_blocks, bronze_ton_native_transfers). |
| `NEXTGEN_TON_XL` | X-Large | Upper arg of `dynamic_warehouse_prehook` — activated automatically on full-refresh runs via `flags.FULL_REFRESH`. Also used for bronze_ton_transactions incremental (3.3B rows). |
| `NEXTGEN_TON_2XL` | 2X-Large | Reserved for backfills / full-refresh of bronze_ton_transactions (AVRO extract of 3.3B × 25 fields). Use via `--vars '{"override_warehouse": "NEXTGEN_TON_2XL"}'`. |

## Provisioning DDL (user runs manually)

NEXTGEN_TON warehouses do **not** exist yet. User runs these DDLs from ACCOUNTADMIN or a role with `CREATE WAREHOUSE` privilege:

```sql
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_TON_SMALL
  WITH WAREHOUSE_SIZE = 'SMALL'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'NextGen TVM/TON warehouse — default bronze incremental tier (low-volume fact types).';

CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_TON_LARGE
  WITH WAREHOUSE_SIZE = 'LARGE'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'NextGen TVM/TON warehouse — mid-tier for jetton events + derived blocks/native transfers.';

CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_TON_XL
  WITH WAREHOUSE_SIZE = 'XLARGE'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'NextGen TVM/TON warehouse — default for bronze_ton_transactions (3.3B rows) incremental + full-refresh burst for smaller fact types.';

CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_TON_2XL
  WITH WAREHOUSE_SIZE = 'XXLARGE'
  AUTO_SUSPEND = 60
  AUTO_RESUME = TRUE
  INITIALLY_SUSPENDED = TRUE
  COMMENT = 'NextGen TVM/TON warehouse — reserved for bronze_ton_transactions full-refresh / large backfill.';

GRANT USAGE, OPERATE ON WAREHOUSE NEXTGEN_TON_SMALL TO ROLE PC_DBT_ROLE;
GRANT USAGE, OPERATE ON WAREHOUSE NEXTGEN_TON_LARGE TO ROLE PC_DBT_ROLE;
GRANT USAGE, OPERATE ON WAREHOUSE NEXTGEN_TON_XL    TO ROLE PC_DBT_ROLE;
GRANT USAGE, OPERATE ON WAREHOUSE NEXTGEN_TON_2XL   TO ROLE PC_DBT_ROLE;
```

Verify with:
```sql
SHOW WAREHOUSES LIKE 'NEXTGEN_TON_%';
```

## Per-model Warehouse Assignments

| Model | Size | Rationale |
|---|---|---|
| bronze_ton_blocks | LARGE/XL | Derived DISTINCT over tx AVRO; scan-heavy but projection is narrow. |
| bronze_ton_transactions | XL/2XL | 3.3B rows, 25-field AVRO extract. Largest model; matches bronze_solana_transactions tier. |
| bronze_ton_token_transfers (jetton events) | SMALL/XL | 780M rows, 17-field AVRO extract + decimal-adjust join to stablecoin seed. |
| bronze_ton_native_transfers | LARGE/XL | Derived from transactions — same RAW source but narrower projection. |

Open item for Phase H: measure actual runtimes on dev vs. prod and adjust down where possible. Initial sizes are intentionally conservative to guarantee the first run lands cleanly.
