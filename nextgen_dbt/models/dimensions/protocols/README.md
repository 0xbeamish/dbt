# Dim Protocols Flow

## Layer Responsibilities

**Raw**
- Lightweight views over source data (seed CSV).
- No transformations; just expose columns for bronze to consume.

**Bronze**
- Apply column renames, type casts, and basic filtering.
- Generate immutable `protocol_id` surrogate key from `protocol_code`.
- Incremental tables keyed on `(protocol_code, observed_at)` to preserve every upstream snapshot.
- No SCD2 logic here—bronze just captures raw changes.

**Silver**
- Type-2 SCD model implementing historical change tracking.
- Compute `change_id` + `attribute_hash`, detect actual attribute changes via lag/lead windowing, and emit effective dates.
- Maintains complete historical dimension for audit trail.

**Gold**
- `protocols` view providing published dimension table.
- Simple pass-through from silver (no additional transformations).
- Exposes both `protocol_id` (immutable surrogate key) and `protocol_code` (natural business key).

## Workflow

1. Update `nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv` with new or changed protocols. `protocol_code` must be unique and not null at the seed level — one row per protocol organization. Per-chain or per-product variants belong in `protocol_contracts_seed`, not here.
2. Run `dbt seed --select protocols_seed` (if seed changed).
3. Run `dbt run --select protocols` (builds raw views → bronze incremental → silver SCD2 → gold view).
4. Run `dbt test --select protocols` to verify data integrity.

**Initial setup / full rebuild:**
```bash
cd nextgen_dbt
source ../venv/bin/activate
DBT_PROFILES_DIR=.. dbt seed --select protocols_seed --full-refresh
DBT_PROFILES_DIR=.. dbt run --select protocols+ --full-refresh --vars '{"allow_full_refresh_protocols": true}'
DBT_PROFILES_DIR=.. dbt test --select protocols
```

**Key points:**
- Bronze captures every upstream snapshot; incremental merges on `(protocol_code, observed_at)`.
- Silver filters for new `change_ts` values from bronze, then computes `change_id` and SCD2 effective dates.
- Gold provides published view with both immutable surrogate key and natural business key.
- Avoid `--full-refresh` on silver unless necessary (protected by `allow_full_refresh_protocols` variable).

---

## Key Fields

### Identity Fields
- **protocol_id**: Immutable surrogate key (hash of protocol_code). Used for FK relationships in fact tables.
- **protocol_code**: Natural business identifier (e.g., 'uniswap', 'aave', 'compound'). Lowercase normalized.
- **protocol_name**: Display name of the protocol.
- **protocol_name_clean**: Cleaned version of protocol name for matching.

### Classification Fields
- **protocol_type**: Type classification (e.g., 'dex', 'lending', 'bridge')
- **category_code**: Primary category classification
- **subcategory_code**: Secondary category classification

### External IDs
- **coingecko_id**: CoinGecko ID for token pricing
- **defillama_protocol_id**: DefiLlama ID for TVL metrics
- **ecosystem_id**: Reference to ecosystem dimension

### Metadata Fields
- **token_symbol**: Protocol's native token symbol
- **icon_url**: URL to protocol icon/logo
- **description**: Protocol description
- **website_url**, **github_url**: Protocol URLs
- **x_handle**, **discord_handle**: Social media handles
- **developer_org**, **developer_contact_email**, **developer_contact_x**: Developer contact info
- **aliases**: JSON array of alternative protocol names
- **metadata_json**: Additional metadata as JSON object

### Control Fields
- **is_visible**: Whether protocol is visible in public interfaces
- **updated_by**: User or system that last updated this record
- **source_system**: Source system identifier (typically 'seed')

### SCD Type 2 Fields
- **effective_start_ts**: When this version became effective
- **effective_end_ts**: When this version stopped being effective (9999-12-31 for current)
- **is_current**: Boolean indicating current version
- **change_id**: Unique identifier for this change
- **protocol_sk**: Version-specific surrogate key
- **attribute_hash**: MD5 hash of mutable attributes for change detection
- **ingested_at**: When this record was loaded

---

## Data Quality

The protocols dimension includes comprehensive data quality tests in `gold/tests.yml`:

- **Not Null Tests**: Core fields like protocol_id, protocol_code, protocol_name, is_visible
- **Unique Test**: change_id must be unique across all versions
- **Seed Uniqueness**: `protocol_code` must be unique and not null in `protocols_seed.csv`. Hard guarantee — duplicate `protocol_code` rows in the seed produce multiple `is_current=true` rows in `silver_protocols` and break downstream FK joins on `artemis_protocol_id`.
- **SCD Type 2 Integrity**: Ensures only one current version exists per protocol_code

Run tests with:
```bash
dbt test --select protocols
```

---

## Architecture Alignment

The protocols dimension follows the same pattern as the chains dimension:
- **Immutable surrogate key** (protocol_id) constant across all SCD2 versions
- **Natural business key** (protocol_code) for human-readable identification
- **Version-specific surrogate key** (protocol_sk) unique per SCD2 version
- **Single-source architecture** (seed-only, no manual source)
- **Protected from full refresh** in silver layer

This alignment ensures consistency across all dimension tables in the data warehouse.
