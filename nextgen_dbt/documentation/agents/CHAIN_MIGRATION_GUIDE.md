# Chain Migration Guide

> Consolidated reference for adding EVM chains to NextGen dbt. Covers all 3 providers (Dune, Flipside, Goldsky).
> Replaces: `DUNE_CHAIN_MIGRATION_GUIDE.md`, `FLIPSIDE_CHAIN_MIGRATION_GUIDE.md`, `GOLDSKY_CHAIN_MIGRATION_GUIDE.md`, `ADD_NEW_GOLDSKY_CHAIN.md`, `CHAIN_IMPLEMENTATION_PROMPT.md`.

---

## Quick Reference

### Reference Implementations by Provider

| Provider | L1 Reference | L2 Reference |
|----------|-------------|-------------|
| **Dune** | `models/chains/evm/kaia/dune/` | `models/chains/evm/zksync/dune/` |
| **Flipside** | `models/chains/evm/ethereum/flipside/` | `models/chains/evm/base/flipside/` |
| **Goldsky** | `models/chains/evm/celo/goldsky/` | `models/chains/evm/abstract/goldsky/` |

### Provider Comparison

| Feature | Flipside | Dune | Goldsky |
|---------|----------|------|---------|
| Gas Price Units | Gwei (multiply 1e9 in Bronze) | Wei (use directly) | Wei string (cast to float) |
| Timezone | UTC | America/Los_Angeles (convert in Bronze) | UTC |
| Block Date | Compute in Bronze | Pre-computed (use directly) | Compute in Bronze |
| Nonce (Blocks) | Numeric | Hex WITHOUT 0x | Hex WITH 0x |
| Transaction Type | Numeric (0,1,2) | String (parse in Bronze) | Numeric |
| TX Addresses in Events | Yes (`origin_from/to_address`) | Yes (`TX_FROM_HEX`/`TX_TO_HEX`) | No (join in Silver) |
| TX Addresses in Traces | Yes | Yes (`TX_FROM_HEX`/`TX_TO_HEX`) | No (join in Silver) |
| origin_function_signature | Yes | No (NULL pad) | No (NULL pad) |
| Signature Fields (r,s,v) | Yes (Ethereum) | No (NULL pad) | No (NULL pad) |
| Topics Format | Individual columns | Individual columns | Comma-separated string |
| Column Access Pattern | Standard SQL | Quote reserved keywords | `parquet_raw:col::type` |
| Source Location | External tables | `zksync_dune.<chain>.*` | `LANDING_DATABASE.PROD_LANDING.raw_{chain}_*_parquet` |

### Layer Responsibilities (NON-NEGOTIABLE)

| Layer | Allowed | Forbidden |
|-------|---------|-----------|
| **RAW** | Column selection, type casting, deduplication, test mode filtering | Renames, LOWER(), calculations, transformations, business logic |
| **BRONZE** | ALL transformations (LOWER, hex conversions, renames, calculations, hashing, chain metadata) | Joins to data tables (except `gold_chains_metadata`) |
| **SILVER** | Joins for enrichment (events to transactions), UNION operations, minimal transforms | Heavy transformations (those go in Bronze) |
| **GOLD** | Thin SELECT from Silver/Bronze, `gold_columns()` macro, test mode filtering | Heavy transformations, joins, calculations |

---

## Phase 0: Prerequisites

### 0.1 Snowflake Warehouses

```sql
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_{CHAIN}_XL
    WITH WAREHOUSE_SIZE='XLARGE' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_{CHAIN}_SMALL
    WITH WAREHOUSE_SIZE='SMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
```

### 0.2 Chain Seed

Add row to `models/dimensions/chains/seeds/chains_seed.csv`. See `DIM_CHAINS_SETUP.md` for the 26-field reference.

**Required Metadata Fields (26 total):**

**Chain Identity:**
- `chain` (lowercase identifier)
- `vm_type` (typically "evm")
- `chain_id_format` (typically "eip155")
- `chain_id_reference` (EIP-155 chain ID as VARCHAR)
- `legacy_chain_agnostic_id` (format: "eip155:123")

**Native Token:**
- `native_token_symbol` (uppercase, e.g., "ETH")
- `native_token_decimals` (typically 18)
- `chain_type` ("layer-1" or "layer-2")
- `chain_category` (typically "smart-contracts")
- `coingecko_id` (lowercase CoinGecko identifier)

**Optional Identifiers:**
- `wormhole_id` (integer or empty)
- `gas_token_symbol` (uppercase, typically same as native for L1)
- `gas_token_decimals` (typically 18)
- `gas_token_coingecko_id` (lowercase)

**L2-Specific (if layer-2):**
- `settlement_chain_id` (VARCHAR chain ID, e.g., "1" for Ethereum, empty for L1)
- `tech_stack` (e.g., "zk-stack", "op-stack", "arbitrum-nitro")
- `da_layer` (e.g., "ethereum", "celestia")

**Display and Metadata:**
- `display_name` (human-readable name)
- `block_explorer_url` (full URL with protocol)

**Flags:**
- `is_stablecoin_supported` (TRUE/FALSE)
- `is_bam_supported` (TRUE/FALSE) - Check `dbt/models/bam_models/all_chains/all_chains_gas_dau_txns_by_application.sql`
- `is_expensive` (TRUE/FALSE) - Confirm with user
- `is_testnet` (TRUE/FALSE)
- `is_active` (TRUE/FALSE)
- `added_by` (username)
- `enforced_token_decimals` (optional, leave empty unless the chain enforces a specific token decimal override)

After adding the seed row, build the dimension table:

```bash
dbt seed --select chains_seed
dbt run --select +gold_chains_metadata
```

**Verification Query:**

```sql
SELECT artemis_chain_id, chain, vm_type, chain_id_reference,
       native_token_symbol, gas_token_symbol, settlement_chain_id, is_current
FROM GOLD.CHAINS_METADATA.chains
WHERE chain = '{chain_name}' AND is_current = true;
-- Expected: 1 row with is_current = true
```

This step MUST succeed before proceeding. Bronze layer models cross-join to `gold_chains_metadata` to get `artemis_chain_id` and `vm_type`.

### 0.3 evm_chains_config

Add entry to `macros/config/evm_chains_config.sql`:

```python
{'name': '{chain}', 'model_ref': 'gold_{chain}', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': []}
```

### 0.4 dbt_project.yml

Add directory config under `models.artemis_nextgen.chains.evm`:

```yaml
{chain}:
  +group: {chain}
  {provider}:
    raw:
      +database: RAW
      +schema: {CHAIN_UPPER}
      +materialized: incremental
    bronze:
      +database: BRONZE
      +schema: {CHAIN_UPPER}
      +materialized: incremental
    silver:
      +database: SILVER
      +schema: {CHAIN_UPPER}
      +materialized: incremental
    gold:
      +database: GOLD
      +schema: {CHAIN_UPPER}
      +materialized: incremental
```

### 0.5 Group Definition

Add to `models/_groups.yml`:

```yaml
- name: {chain}
  owner:
    name: {author}
    email: {email}
```

### 0.6 Pre-Migration Research (Legacy Code Review)

If the chain has an existing legacy implementation:

- Review `dbt/models/staging/<chain>/` for existing implementation files
- Check source definitions: `__<chain>__sources.yml` or `<chain>_sources.yml`
- Identify chain-specific conditionals in macros
- Document non-standard data flows, business logic requirements (e.g., stablecoin premint addresses)
- Review provider-specific macros:
  - **Dune**: `macros/dune/clean_dune_events.sql`, `macros/dune/clean_dune_evm_native_token_transfers.sql`
  - **Goldsky**: `macros/goldsky/clean_goldsky_events_v2.sql`, `macros/goldsky/clean_goldsky_transactions.sql`, `macros/goldsky/clean_goldsky_traces.sql`
- Review general chain intricacy macros:
  - `macros/address_balances/evm_address_balances.sql`
  - `macros/address_balances/evm_address_credits.sql` (note chain exclusions)
  - `macros/address_balances/evm_address_debits.sql` (note chain exclusions)
  - `macros/standardization/decode_artemis_events.sql`
  - `macros/stablecoins/agg_chain_stablecoin_transfers.sql` (chain-specific mint/burn logic)
- Check for data quality issues: excluded transaction hashes, backfill sources, missing data gap-fill sources

**Key Questions to Resolve:**
- L1 vs L2? Affects `l1_fee` field handling and `additional_chain_metadata`
- Missing columns compared to reference chain?
- Known data quality issues?
- Chain-specific business rules?
- Traces availability? (Goldsky: query `LANDING_DATABASE.PROD_LANDING` for `raw_{chain}_traces_parquet`)

### 0.7 Sample Data Review

Review sample data from the provider to confirm column formats before coding:

- **Dune**: Obtain sample CSVs for blocks, transactions, logs, traces
- **Flipside**: Query source tables with LIMIT 1000
- **Goldsky**: Query parquet tables with LIMIT 1000
  - Check nonce format (hex with 0x prefix, hex without 0x, or numeric)
  - Check value format (hex with 0x prefix or decimal string)

---

## Phase 1: RAW Layer

**Rule**: Extract AS-IS from source. Type cast for schema safety only. No renames, no LOWER(), no calculations.

### Directory Structure

```
models/chains/evm/{chain}/{provider}/raw/
  {chain}_sources.yml
  raw_{chain}_blocks.sql
  raw_{chain}_transactions.sql
  raw_{chain}_events.sql
  raw_{chain}_traces.sql          (if available)
  raw_{chain}_backfill_events.sql  (if backfill data exists - Goldsky)
  raw_{chain}_missing_events.sql   (if manual gap-fill data exists - Goldsky)
  schema.yml
```

### Common Config

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    unique_key="{unique_key}",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    database="RAW",
    schema="{CHAIN_UPPER}",
    group="{chain}"
) }}
```

### Incremental Processing

All RAW models use:
- `get_lookback_days()` combined with `build_date_cte_filter()` for incremental processing
- `build_date_pred_filter()` for target table partition pruning
- Deduplication with `qualify row_number()` if the reference implementation uses it

### Dune RAW Patterns

**Source**: `{{ source("{CHAIN}_DUNE", "transactions") }}`

```sql
-- Quote reserved keywords: "FROM", "TO", "HASH", "INDEX", "TYPE"
-- Use _HEX columns for addresses/hashes (not binary)
-- Keep BLOCK_TIME as-is (LA timezone, convert in Bronze)
-- BLOCK_DATE is pre-computed -- use directly
SELECT
    BLOCK_TIME,
    BLOCK_NUMBER::number(38,0),
    "FROM" as "FROM",           -- reserved keyword
    FROM_HEX::varchar,          -- use hex variant
    HASH_HEX::varchar,
    GAS_PRICE::number(19,0),    -- already Wei
    VALUE::number(38,0),
    VALUE_BINARY::varchar,      -- hex string for precise values
    BLOCK_DATE::date
FROM {{ source("{CHAIN}_DUNE", "transactions") }}
```

**Key Notes:**
- Dune column names are uppercase
- `*_HEX` columns are lowercase hex with 0x prefix -- prefer these in Bronze
- `FROM`, `TO`, `TYPE`, `HASH`, `INDEX` are SQL reserved keywords -- must quote

### Flipside RAW Patterns

**Source**: `{{ source("{CHAIN}_FLIPSIDE", "fact_transactions") }}`

```sql
-- Standard column access, no special quoting
-- Addresses mixed case (normalize in Bronze)
-- Gas prices in GWEI (convert in Bronze)
SELECT
    block_timestamp,            -- already UTC
    block_number,
    tx_hash,
    from_address,               -- mixed case
    gas_price,                  -- GWEI!
    value,
    nonce                       -- already numeric
FROM {{ source("{CHAIN}_FLIPSIDE", "fact_transactions") }}
```

### Goldsky RAW Patterns

**Source**: `{{ ref("landing_{chain}_blocks_parquet") }}` or `{{ source("PROD_LANDING", "raw_{chain}_blocks_parquet") }}`

```sql
-- Parquet extraction pattern
SELECT
    parquet_raw:block_timestamp::timestamp_ntz as block_timestamp,
    parquet_raw:number::number(38,0) as number,
    parquet_raw:hash::varchar as hash,
    parquet_raw:nonce::varchar as nonce,        -- hex WITH 0x prefix
    parquet_raw:gas_used::number(38,0) as gas_used,
    parquet_raw:value::varchar as value         -- may be hex or decimal string
FROM {{ ref("landing_{chain}_blocks_parquet") }}
```

**Key Notes:**
- All columns stored in `parquet_raw` JSON-like column, accessed via `parquet_raw:column_name::type`
- Must explicitly extract all columns (cannot use `SELECT *`)
- Column names are lowercase
- No reserved keyword quoting needed
- Keep values as strings in RAW (convert in Bronze)

### Validation

```bash
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
```

**Success Criteria:**
- All RAW models build without errors
- Row counts reasonable
- NO transformations applied (addresses still mixed case, hex strings preserved)
- Test mode limits data appropriately (1-day lookback with test_mode)

---

## Phase 2: Bronze Layer

**Rule**: ALL transformations happen here. Address normalization, hex conversions, timestamp conversions, chain metadata injection, row hashing.

### Directory Structure

```
models/chains/evm/{chain}/{provider}/bronze/
  bronze_{chain}_blocks.sql
  bronze_{chain}_transactions.sql
  bronze_{chain}_events.sql
  bronze_{chain}_traces.sql          (if available)
  bronze_{chain}_backfill_events.sql  (if backfill data - Goldsky, view materialization)
  bronze_{chain}_missing_events.sql   (if gap-fill data - Goldsky, view materialization)
  schema.yml
```

### Common Config

```sql
{{ config(
    alias="fact_{asset_type}",
    materialized="incremental",
    unique_key="{unique_key}",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    merge_exclude_columns=["{unique_key}", "ingested_at"],
    snowflake_warehouse='NEXTGEN_{CHAIN}_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_{CHAIN}_SMALL', 'NEXTGEN_{CHAIN}_XL')],
    database="BRONZE",
    schema="{CHAIN_UPPER}",
    group="{chain}"
) }}
```

### CTE Structure (mirror reference)

All Bronze models follow the same CTE pattern:

```sql
{% set lookback_days = get_lookback_days() %}

with raw_data as (
    select * from {{ ref("raw_{chain}_{asset_type}") }}
    where {{ build_date_cte_filter(date_column='block_timestamp', lookback_days=lookback_days) }}
),

chain_assignment as (
    select artemis_chain_id, chain, vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = '{chain}' and is_current = true
),

transformed as (
    select
        -- all transformations here
        ca.artemis_chain_id,
        ca.vm_type,
        '{provider}' as source_system,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from raw_data rt
    cross join chain_assignment ca
),

with_hash as (
    select
        *,
        md5(concat_ws('|', ...)) as source_row_hash
    from transformed
)

select * from with_hash
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
```

**Note:** The `build_date_cte_filter` and `build_hash_based_filter` macros handle `is_incremental()` checks internally -- no `{% if is_incremental() %}` wrappers are needed.

### Address Normalization (all providers)

```sql
lower(rt.from_address)::varchar(16777216) as from_address,
lower(rt.to_address)::varchar(16777216) as to_address,
lower(rt.contract_address)::varchar(16777216) as contract_address,
```

### Timestamp and Date Conversions

**Dune** (LA timezone to UTC, block_date pre-computed):

```sql
convert_timezone('America/Los_Angeles', 'UTC', rt.block_time)::timestamp_ntz(9) as block_timestamp,
rt.block_date::date as block_date,  -- pre-computed by Dune
```

**Flipside** (already UTC, compute block_date):

```sql
rt.block_timestamp::timestamp_ntz(9) as block_timestamp,  -- already UTC
rt.block_timestamp::date as block_date,  -- compute from timestamp
```

**Goldsky** (already UTC, compute block_date):

```sql
rt.block_timestamp::timestamp_ntz(9) as block_timestamp,  -- already UTC
rt.block_timestamp::date as block_date,  -- compute from timestamp
```

### Gas Price Conversions

**Flipside** (CRITICAL -- Gwei to Wei):

```sql
(rt.gas_price * 1e9)::float as gas_price,
(rt.effective_gas_price * 1e9)::float as effective_gas_price,
(rt.max_fee_per_gas * 1e9)::float as max_fee_per_gas,
(rt.max_priority_fee_per_gas * 1e9)::float as max_priority_fee_per_gas,
coalesce(rt.max_fee_per_gas, rt.gas_price) * 1e9 as effective_gas_price,  -- fallback pattern
```

**Dune** (already Wei, no conversion):

```sql
rt.GAS_PRICE::float as gas_price,
coalesce(rt.MAX_FEE_PER_GAS, rt.GAS_PRICE)::float as effective_gas_price,
rt.MAX_FEE_PER_GAS::float as max_fee_per_gas,
rt.MAX_PRIORITY_FEE_PER_GAS::float as max_priority_fee_per_gas,
```

**Goldsky** (string to float, already Wei):

```sql
try_cast(rt.gas_price as float) as gas_price,
-- Or for hex-aware conversion:
coalesce(
    case
        when rt.gas_price is null or trim(rt.gas_price) = '' then null
        when upper(trim(rt.gas_price)) like '0X%' then try_to_number(trim(rt.gas_price), 16)
        else try_cast(trim(rt.gas_price) as number)
    end,
    0
)::float as gas_price,
```

### Transaction Fee Computation (all providers)

```sql
(gas_used * effective_gas_price / 1e18)::float as tx_fee,  -- Wei to native token units
```

### Nonce Hex Conversions (Blocks)

**Dune** (hex WITHOUT 0x prefix):

```sql
-- Safe hex-to-number conversion for Dune nonce (no 0x prefix)
try_to_number(
    nullif(ltrim(nullif(trim(nonce_hex), ''), '0'), ''),
    repeat('X', greatest(length(nullif(ltrim(nullif(trim(nonce_hex), ''), '0'), '')), 1))
) as nonce
-- Or simpler:
try_to_number(rb.NONCE, 16)::number(38,0) as nonce
```

**Goldsky** (hex WITH 0x prefix):

```sql
case
    when nonce like '0x%' then
        try_to_number(
            nullif(ltrim(substr(nonce, 3), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(substr(nonce, 3), '0'), '')), 1))
        )
    else try_cast(nonce as number)
end::number(38,0) as nonce
-- Or simpler pattern:
case
    when nonce is null or trim(nonce) = '' then null
    when upper(trim(nonce)) like '0X%' then try_to_number(trim(nonce), 16)
    else try_cast(trim(nonce) as number)
end::number(38,0) as nonce
```

**Flipside** (already numeric):

```sql
rt.nonce::number(38,0) as nonce
```

### Transaction Type Parsing

**Dune** (string to numeric):

```sql
case
    when rt.TYPE = 'TxTypeLegacyTransaction' then 0
    when rt.TYPE = 'TxTypeEthereumAccessList' then 1
    when rt.TYPE = 'TxTypeEthereumDynamicFee' then 2
    when rt.TYPE = 'Blob' then 3
    else try_cast(rt.TYPE as number)
end::number(38,0) as tx_type
```

**Flipside** (already numeric):

```sql
rt.type::number(38,0) as tx_type
```

**Goldsky** (already numeric or string number):

```sql
rt.tx_type::number(38,0) as tx_type
-- Or for string-to-number:
try_cast(rt.type as number)::number(38,0) as tx_type
```

### Value Field Conversions

**Dune** (VALUE is numeric, VALUE_BINARY is hex):

```sql
-- value (float, native token units)
(rt.VALUE::float / 1e18)::float as value,

-- value_precise_raw (numeric string in Wei)
coalesce(
    try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::varchar,
    rt.VALUE::varchar,
    '0'
) as value_precise_raw,

-- value_precise (numeric string in native token units)
coalesce(
    (try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)::float / 1e18)::varchar,
    '0'
) as value_precise
```

**KNOWN GOTCHA -- Dune Traces**: Dune traces have `VALUE` as `number(38,0)` and `VALUE_BINARY` as hex string. Use `rt.VALUE` directly for `value_precise_raw` -- NOT `try_to_number(rt.VALUE_BINARY)` which returns NULL on hex.

**Flipside** (already float/numeric):

```sql
rt.value::float as value,
rt.value::varchar as value_precise_raw,
(rt.value / 1e18)::varchar as value_precise
```

**Goldsky** (string, may be hex or decimal):

```sql
-- Convert value (hex OR decimal string) to number
(coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16),  -- Try hex first
    try_to_number(nullif(trim(rt.value), ''))        -- Fallback to decimal
)::float / 1e18)::float as value,

-- value_precise_raw: Numeric string in Wei
coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16)::varchar,
    try_to_number(nullif(trim(rt.value), ''))::varchar,
    '0'
) as value_precise_raw
```

### Transaction Addresses in Events

**Dune** (provided directly in logs):

```sql
-- Bronze events: Use TX_FROM_HEX/TX_TO_HEX directly
lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address,
lower(rt.TX_TO_HEX)::varchar(16777216) as tx_to_address,
```

**Flipside** (provided as origin_from/to_address):

```sql
-- Bronze events: Rename origin columns
lower(re.origin_from_address)::varchar(16777216) as tx_from_address,
lower(re.origin_to_address)::varchar(16777216) as tx_to_address,

-- Keep origin_function_signature (Flipside provides it)
re.origin_function_signature::varchar(16777216) as origin_function_signature
```

**Goldsky** (NOT in logs -- leave NULL, join in Silver):

```sql
-- Bronze events: NULL pad (enriched in Silver via join)
null::varchar(16777216) as tx_from_address,
null::varchar(16777216) as tx_to_address,
null::varchar(16777216) as origin_function_signature,
```

### Topics Handling

**Dune** (individual columns, use _HEX variants):

```sql
lower(rt.TOPIC0_HEX)::varchar as topic_0,
lower(rt.TOPIC1_HEX)::varchar as topic_1,
lower(rt.TOPIC2_HEX)::varchar as topic_2,
lower(rt.TOPIC3_HEX)::varchar as topic_3,
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    lower(rt.TOPIC0_HEX), lower(rt.TOPIC1_HEX),
    lower(rt.TOPIC2_HEX), lower(rt.TOPIC3_HEX)
))::variant as topics
```

**Flipside** (individual columns):

```sql
re.topic_0::varchar as topic_0,
re.topic_1::varchar as topic_1,
re.topic_2::varchar as topic_2,
re.topic_3::varchar as topic_3,
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    re.topic_0, re.topic_1, re.topic_2, re.topic_3
))::variant as topics
```

**Goldsky** (comma-separated string -- must split):

```sql
split_part(rt.topics, ',', 1)::varchar as topic_0,
nullif(split_part(rt.topics, ',', 2), '')::varchar as topic_1,
nullif(split_part(rt.topics, ',', 3), '')::varchar as topic_2,
nullif(split_part(rt.topics, ',', 4), '')::varchar as topic_3,
ARRAY_COMPACT(ARRAY_CONSTRUCT(
    split_part(rt.topics, ',', 1),
    nullif(split_part(rt.topics, ',', 2), ''),
    nullif(split_part(rt.topics, ',', 3), ''),
    nullif(split_part(rt.topics, ',', 4), '')
))::variant as topics
```

### NULL Padding (fields not provided by source)

```sql
-- Fields the provider doesn't have -- NULL with correct type
null::varchar(16777216) as origin_function_signature,  -- Dune/Goldsky
null::varchar(16777216) as r,                          -- Dune/Goldsky
null::varchar(16777216) as s,                          -- Dune/Goldsky
null::number(38,0) as v,                               -- Dune/Goldsky
null::number(38,0) as y_parity,                        -- Dune/Goldsky
null::variant as access_list,                          -- Goldsky
null::variant as authorization_list,                   -- Goldsky
```

### additional_chain_metadata (VARIANT)

Pack chain-specific fields not in the Gold schema:

```sql
-- L2 chains: l1_fees, zk_rollup, op_stack domains
object_construct_keep_null(
    'l1_fees', object_construct_keep_null(
        'l1_fee', rt.l1_fee,
        'l1_gas_used', rt.l1_gas_used,
        'l1_gas_price', rt.l1_gas_price,
        'l1_block_number', rt.l1_block_number
    ),
    'chain_specific_fees', object_construct_keep_null(
        'priority_fee_per_gas', rt.priority_fee_per_gas
    )
) as additional_chain_metadata

-- L1 chains with no extra fields:
null::variant as additional_chain_metadata
```

### L1/L2 Fee Fields (Transactions)

```sql
-- L2 chains (e.g., Abstract, zkSync):
coalesce(try_cast(rt.receipt_l1_fee as float), 0)::float as l1_fee,
object_construct_keep_null(
    'l1_fee', rt.receipt_l1_fee,
    'l1_gas_used', rt.receipt_l1_gas_used,
    'l1_gas_price', rt.receipt_l1_gas_price,
    'l1_block_number', rt.receipt_l1_block_number,
    'l1_fee_scalar', rt.receipt_l1_fee_scalar
)::variant as l1_transaction_metadata

-- L1 chains (Ethereum, Kaia):
null::float as l1_fee,
null::variant as l1_transaction_metadata
```

### Row Hashing

```sql
-- Include ONLY mutable fields. Exclude immutable (block_number, tx_hash, etc.)
-- Exclude metadata (ingested_at, updated_at, source_row_hash itself)
md5(concat_ws('|',
    coalesce(lower(rt.from_address), ''),
    coalesce(lower(rt.to_address), ''),
    coalesce(rt.value::varchar, ''),
    coalesce(rt.data, ''),
    coalesce(rt.gas_used::varchar, ''),
    coalesce(rt.gas_limit::varchar, ''),
    {{ normalize_numeric_for_hash('rt.gas_price', precision=0) }},
    {{ normalize_numeric_for_hash('rt.effective_gas_price', precision=0) }},
    {{ normalize_numeric_for_hash('rt.max_fee_per_gas', precision=0) }},
    {{ normalize_numeric_for_hash('rt.max_priority_fee_per_gas', precision=0) }}
)) as source_row_hash
```

**For Dune/Flipside events** (where tx addresses are in Bronze):

```sql
-- Include tx_from_address and tx_to_address in Bronze hash
-- since they're available from the provider directly
md5(concat_ws('|',
    coalesce(lower(e.contract_address), ''),
    coalesce(lower(e.tx_from_address), ''),
    coalesce(lower(e.tx_to_address), ''),
    coalesce(e.topic_0, ''),
    coalesce(e.topic_1, ''),
    coalesce(e.topic_2, ''),
    coalesce(e.topic_3, ''),
    coalesce(e.data, '')
)) as source_row_hash
```

### Validation

```bash
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
```

**Success Criteria:**
- All models build successfully
- Addresses are lowercase (spot-check)
- Numeric fields are proper types (not hex strings)
- `artemis_chain_id` and `vm_type` populated
- `source_row_hash` computed for all rows
- Block dates computed correctly
- Gas prices in correct units (Wei)

---

## Phase 3: Silver Layer

Most chains need only disabled stubs or simple pass-throughs. Active Silver is required only when enrichment joins are needed.

### Directory Structure

```
models/chains/evm/{chain}/{provider}/silver/
  silver_{chain}_blocks.sql
  silver_{chain}_transactions.sql
  silver_{chain}_events.sql
  silver_{chain}_traces.sql (if available)
  schema.yml
```

### When Silver Is a Disabled Stub

For blocks and transactions (all providers), and for events/traces on Dune/Flipside:

```sql
{{ config(enabled=false, group="{chain}") }}
-- Silver {chain} {asset_type}: disabled stub
-- Bronze-to-Gold direct (no enrichment needed)
select * from {{ ref("bronze_{chain}_{asset_type}") }}
```

When Silver is disabled, Gold references Bronze directly.

### When Silver Is a Simple Pass-Through

If Silver is enabled but only passes data through without enrichment:

```sql
{% set lookback_days = get_lookback_days() %}

select
    -- all columns from Bronze
    source_row_hash  -- carry forward from Bronze (no recomputation)
from {{ ref("bronze_{chain}_{asset_type}") }}
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    and {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash', lookback_days=lookback_days) }}
```

**Key**: Do NOT recompute `source_row_hash` if no mutable content changed.

### When Silver Requires Event Enrichment (Goldsky Only)

Goldsky does NOT provide transaction addresses in logs. Must join events to transactions:

```sql
select
    e.block_number,
    e.block_timestamp,
    e.block_date,
    e.transaction_hash,
    e.transaction_index,
    e.event_index,
    e.contract_address,
    e.topics,
    e.topic_0,
    e.topic_1,
    e.topic_2,
    e.topic_3,
    e.data,
    e.event_removed,
    e.origin_function_signature,
    e.tx_succeeded,
    e.topic_data,
    lower(t.from_address)::varchar(16777216) as tx_from_address,
    lower(t.to_address)::varchar(16777216) as tx_to_address,
    e.artemis_chain_id,
    e.vm_type,
    e.source_system,
    e.ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Recompute hash after enrichment
    md5(concat_ws('|',
        e.source_row_hash,
        coalesce(lower(t.from_address), ''),
        coalesce(lower(t.to_address), '')
    )) as source_row_hash
from bronze_events e
left join bronze_transactions t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

The Bronze data CTEs should use `build_date_cte_filter`:

```sql
with bronze_events as (
    select * from {{ ref("bronze_{chain}_events") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),
bronze_transactions as (
    select * from {{ ref("bronze_{chain}_transactions") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),
events_enriched as (
    -- join logic here
)
```

**Important Notes:**
- Silver events join to `bronze_{chain}_transactions` (not Silver transactions) for enrichment
- Must recompute `source_row_hash` to include the new enrichment fields
- Same pattern applies to Silver traces for Goldsky (must join for tx addresses)

### Goldsky Trace Enrichment

If traces are available for Goldsky, they also need tx address enrichment:

```sql
select
    tr.*,
    lower(t.from_address)::varchar(16777216) as tx_from_address,
    lower(t.to_address)::varchar(16777216) as tx_to_address,
    md5(concat_ws('|',
        tr.source_row_hash,
        coalesce(lower(t.from_address), ''),
        coalesce(lower(t.to_address), '')
    )) as source_row_hash
from {{ ref("bronze_{chain}_traces") }} tr
inner join {{ ref("bronze_{chain}_transactions") }} t
    on tr.transaction_hash = t.transaction_hash
    and tr.block_number = t.block_number
```

### Genesis Transactions (Ethereum/Flipside Only)

If the chain has genesis transactions (like Ethereum):

```sql
with bronze_transactions as (
    select * from {{ ref("bronze_{chain}_transactions") }}
    {% if is_incremental() %}
        where {{ build_date_cte_filter(date_column='block_date', lookback_days=3) }}
    {% endif %}
),

bronze_genesis as (
    select * from {{ ref("bronze_{chain}_genesis_transactions") }}
    {% if is_incremental() %}
        where {{ build_date_cte_filter(date_column='block_date', lookback_days=3) }}
    {% endif %}
),

unified_txns as (
    select * from bronze_transactions
    union all
    select * from bronze_genesis
)

select * from unified_txns
{% if is_incremental() %}
    where {{ build_hash_based_filter('transaction_hash', hash_column='source_row_hash') }}
{% endif %}
```

### Multi-Source UNION Pattern (Goldsky Backfill/Missing Data)

If the chain has backfill and/or missing data sources:

```sql
{% if not is_incremental() %}
bronze_backfill as (select * from {{ ref("bronze_{chain}_backfill_events") }}),
bronze_missing as (select * from {{ ref("bronze_{chain}_missing_events") }}),
{% endif %}

unified_events as (
    select * from bronze_events
    {% if not is_incremental() %}
    where transaction_hash not in (select transaction_hash from bronze_backfill)
    union all
    select * from bronze_backfill
    union all
    select * from bronze_missing
    where transaction_hash not in (select transaction_hash from bronze_events)
        and transaction_hash not in (select transaction_hash from bronze_backfill)
    {% endif %}
)
```

Priority: backfill > main > missing. Backfill/missing are only included on full refresh.

### Schema Alignment (CRITICAL)

Column order, data types, and column names MUST match Ethereum schema EXACTLY. Use `documentation/overview/SCHEMA_REFERENCE.md` as reference.

**Schema Validation Query (run BEFORE proceeding):**

```sql
WITH your_cols AS (
    SELECT column_name, data_type, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'SILVER'
      AND table_schema = UPPER('{chain}')
      AND table_name = 'SILVER_{CHAIN}_TRANSACTIONS'
),
eth_cols AS (
    SELECT column_name, data_type, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'SILVER'
      AND table_schema = 'ETHEREUM'
      AND table_name = 'SILVER_ETHEREUM_TRANSACTIONS'
)
SELECT
    COALESCE(y.column_name, e.column_name) as column_name,
    y.ordinal_position as your_pos,
    e.ordinal_position as eth_pos,
    y.data_type as your_type,
    e.data_type as eth_type,
    CASE
        WHEN y.data_type = e.data_type AND y.ordinal_position = e.ordinal_position
        THEN 'MATCH' ELSE 'MISMATCH'
    END as status
FROM your_cols y
FULL OUTER JOIN eth_cols e ON y.column_name = e.column_name
ORDER BY COALESCE(y.ordinal_position, e.ordinal_position);
```

### Validation

```bash
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
```

**Success Criteria:**
- All models build successfully
- Schema validation query shows all MATCH (NO mismatches)
- Enrichment complete (tx addresses in events if needed)
- Column order matches Ethereum exactly
- Data types match Ethereum exactly

---

## Phase 4: Gold Layer

**Rule**: Thin SELECT using `gold_columns()` macro. No transformations.

### Directory Structure

```
models/chains/evm/{chain}/{provider}/gold/
  gold_{chain}_blocks.sql
  gold_{chain}_transactions.sql
  gold_{chain}_events.sql
  gold_{chain}_traces.sql (if available)
  schema.yml
```

### Config

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_{asset_type}",
    materialized="incremental",
    unique_key="{unique_key}",
    incremental_strategy="merge",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_{CHAIN}_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_{CHAIN}_SMALL', 'NEXTGEN_{CHAIN}_XL')],
    database="GOLD",
    schema="{CHAIN_UPPER}",
    group="{chain}"
) }}
```

### Pattern

```sql
{% set lookback_days = get_lookback_days() %}

{{ gold_columns('evm', '{asset_type}') }}
from {{ ref("bronze_{chain}_{asset_type}") }}  -- or silver if enrichment needed
where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    and {{ build_hash_based_filter(['transaction_hash'], hash_column='source_row_hash', lookback_days=lookback_days) }}
```

The `gold_columns` macro outputs the canonical column list (26 for blocks, 24 for transactions, 27 for events, 34 for traces).

### Business Logic Flags (if reference includes them)

- **Transactions**: `is_gas_fee`, `is_native_transfer_from_tx`
- **Traces**: `is_native_transfer_from_trace`
- **Events/Blocks**: Usually just pass-through

Copy exact flag logic from reference implementation.

### Test Mode Filtering

```sql
-- Use get_lookback_days() with build_date_pred_filter() for test mode (30-day window)
{% if var('test_mode', false) %}
    and block_date >= current_date - 30
{% endif %}
```

### Validation

```bash
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'
```

**Success Criteria:**
- All models build successfully
- Business logic flags computed correctly (spot-check)
- Test mode limiting data to ~30 days
- Row counts match Silver/Bronze (with test mode applied)

---

## Phase 5: Schema.yml

Create `schema.yml` in each layer directory. Columns must match the SQL output exactly.

Use `/update-schema-files` command to auto-generate from SQL.

### Source Definition (RAW layer)

Each chain needs a source definition file at `raw/{chain}_sources.yml`:

**Dune source pattern:**

```yaml
sources:
  - name: {CHAIN}_DUNE
    database: ZKSYNC_DUNE
    schema: {CHAIN}
    tables:
      - name: blocks
      - name: transactions
      - name: logs
      - name: traces
```

**Flipside source pattern:**

```yaml
sources:
  - name: {CHAIN}_FLIPSIDE
    database: {CHAIN}_FLIPSIDE
    schema: CORE
    tables:
      - name: fact_transactions
      - name: fact_event_logs
      - name: fact_blocks
      - name: fact_traces
```

**Goldsky source pattern:**

```yaml
sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    tables:
      - name: raw_{chain}_blocks_parquet
      - name: raw_{chain}_transactions_parquet
      - name: raw_{chain}_logs_parquet
      - name: raw_{chain}_traces_parquet  # if available
```

---

## Phase 6: Unified EVM Layer Integration

The unified EVM layer is config-driven via `macros/config/evm_chains_config.sql` -- no SQL file edits in model files required.

### Enable Chain in evm_chains_config

Update the chain's entry in `macros/config/evm_chains_config.sql` to move fact types from `available_facts` into `enabled_facts`:

```python
# Before (disabled):
{'name': '{chain}', 'model_ref': 'gold_{chain}', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': []}

# After (enabled):
{'name': '{chain}', 'model_ref': 'gold_{chain}', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': ['blocks', 'events', 'traces', 'transactions']}
```

### How the Macro Works

The `build_evm_union_all_sql` macro (in `macros/sql_operations/build_evm_union_all_sql.sql`):
1. Reads all chains from the `evm_chains_config()` macro
2. Queries the target table to detect new vs existing chains
3. Generates UNION ALL statements with appropriate filtering:
   - New chains: Full load (all historical data)
   - Existing chains: Incremental load (date-based filtering)
4. Adds `_dbt_load_type` observability column

No manual UNION ALL code changes needed.

---

## Phase 7: Testing and Validation

### Compile Check

```bash
dbt compile -s +gold_{chain}_blocks +gold_{chain}_transactions +gold_{chain}_events +gold_{chain}_traces
```

### Layer-by-Layer Test Mode Execution

```bash
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'
```

### Full Pipeline Build

```bash
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'
```

### Full Refresh Test

```bash
dbt run --select +chains.evm.{chain}.* --full-refresh --vars '{"test_mode": true}'
```

### Schema Compatibility (UNION ALL Test)

```sql
SELECT * FROM GOLD.ETHEREUM.fact_transactions
UNION ALL
SELECT * FROM GOLD.{CHAIN_UPPER}.fact_transactions
LIMIT 0;
```

Must not error. If it does, schema is misaligned -- fix in Bronze.

Run this for all four fact types: `fact_transactions`, `fact_events`, `fact_blocks`, `fact_traces`.

### Detailed Schema Comparison

```sql
WITH chain_cols AS (
    SELECT column_name, data_type, numeric_precision, numeric_scale, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'GOLD'
        AND table_schema = '{CHAIN_UPPER}'
        AND table_name = 'FACT_TRANSACTIONS'
),
ethereum_cols AS (
    SELECT column_name, data_type, numeric_precision, numeric_scale, ordinal_position
    FROM INFORMATION_SCHEMA.COLUMNS
    WHERE table_catalog = 'GOLD'
        AND table_schema = 'ETHEREUM'
        AND table_name = 'FACT_TRANSACTIONS'
)
SELECT
    COALESCE(c.column_name, e.column_name) as column_name,
    c.data_type as your_chain_type,
    e.data_type as ethereum_type,
    CASE
        WHEN c.data_type = e.data_type
            AND COALESCE(c.numeric_precision, 0) = COALESCE(e.numeric_precision, 0)
            AND COALESCE(c.numeric_scale, 0) = COALESCE(e.numeric_scale, 0)
        THEN 'MATCH'
        ELSE 'MISMATCH'
    END as status
FROM chain_cols c
FULL OUTER JOIN ethereum_cols e
    ON c.column_name = e.column_name
ORDER BY COALESCE(c.ordinal_position, e.ordinal_position);
```

### Row Count Spot-Check

```sql
SELECT 'RAW' as layer, count(*) FROM RAW.{CHAIN_UPPER}.fact_transactions WHERE block_date >= current_date - 3
UNION ALL
SELECT 'BRONZE', count(*) FROM BRONZE.{CHAIN_UPPER}.fact_transactions WHERE block_date >= current_date - 3
UNION ALL
SELECT 'GOLD', count(*) FROM GOLD.{CHAIN_UPPER}.fact_transactions WHERE block_date >= current_date - 3;
```

### Data Quality Spot-Check

```sql
SELECT transaction_hash, from_address, to_address, gas_price, value, tx_fee
FROM GOLD.{CHAIN_UPPER}.fact_transactions
WHERE block_date = current_date - 1
LIMIT 10;
```

Verify: addresses lowercase, gas_price in Wei, value in native token units.

### Legacy Comparison (if applicable)

```sql
SELECT 'legacy' as source, COUNT(*) as tx_count
FROM PC_DBT_DB.PROD.fact_{chain}_transactions
WHERE block_timestamp >= CURRENT_DATE - 30
UNION ALL
SELECT 'nextgen' as source, COUNT(*) as tx_count
FROM GOLD.{CHAIN_UPPER}.fact_transactions
WHERE block_date >= CURRENT_DATE - 30;
-- Expectation: Within 1% match
```

### MANDATORY: Add `compare_to_legacy` Tests

**`compare_to_legacy` tests are MANDATORY for all gold models where a legacy `FACT_*` table exists in `PC_DBT_DB.PROD`.** This is a requirement, not optional.

#### Step 1: Identify legacy tables that exist

```sql
SELECT table_name FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
WHERE table_schema = 'PROD' AND table_name LIKE 'FACT_{CHAIN_UPPER}_%'
ORDER BY table_name;
```

For each legacy table returned (e.g., `FACT_{CHAIN}_BLOCKS`, `FACT_{CHAIN}_TRANSACTIONS`, `FACT_{CHAIN}_EVENTS`, `FACT_{CHAIN}_TRACES`), you MUST add a `compare_to_legacy` test to the corresponding gold model.

If no legacy table exists for a model type (e.g., the chain has no legacy traces table), skip it and document why in the PR description.

#### Step 2: Add the tests

Follow the Ethereum implementation as the canonical example: `models/chains/evm/ethereum/flipside/gold/schema.yml`.

Each test must:
- Be tagged `legacy_comparison`
- Be gated behind `var('run_legacy_comparison', false)` so it does not run in normal CI or `dbt build`
- Include `unique_key`, `include_columns`, `column_mappings` (where names differ), `aggregate_columns`, `numeric_columns`, and `timestamp_columns`
- Add the legacy table to `models/legacy_sources.yml`

#### Step 3: Run the tests

```bash
# Populate gold tables first
dbt run --select group:{chain} --vars '{"test_mode": true}' --full-refresh

# Run legacy comparison tests
dbt test --select group:{chain} --vars '{"run_legacy_comparison": true}'
```

See `documentation/overview/MACROS.md` (Section 7: Legacy Comparison Test) for full parameter reference and troubleshooting.

### Unified Layer Validation

```bash
dbt run --select chains.evm._all.fact_evm_transactions --vars '{"test_mode": true}'
dbt run --select chains.evm._all.fact_evm_events --vars '{"test_mode": true}'
dbt run --select chains.evm._all.fact_evm_traces --vars '{"test_mode": true}'
dbt run --select chains.evm._all.fact_evm_blocks --vars '{"test_mode": true}'
```

### CORE Layer Verification

```bash
dbt run --select +core.evm.fact_evm_native_transfers --vars '{"test_mode": true}'
dbt run --select +core.evm.agg_evm_address_balances --vars '{"test_mode": true}'
```

### Final Success Checklist

- [ ] All layers build successfully (RAW, BRONZE, SILVER, GOLD)
- [ ] Chain added to all unified tables (transactions, events, traces, blocks)
- [ ] Schema validation passes (UNION ALL test succeeds for all 4 fact types)
- [ ] Row counts within 1% of legacy (if applicable)
- [ ] `compare_to_legacy` tests added for ALL gold models where a legacy `FACT_*` table exists in `PC_DBT_DB.PROD`
- [ ] `compare_to_legacy` tests pass: `dbt test --select group:{chain} --vars '{"run_legacy_comparison": true}'`
- [ ] CORE layer automatically processes chain (native transfers, balances appear)
- [ ] Test mode builds complete in < 30 minutes
- [ ] No type mismatches or schema errors
- [ ] Spot-check metrics look reasonable (addresses lowercase, gas in Wei, fees correct)

---

## Incremental Strategy Summary

| Layer | Strategy | Lookback | Filter Macros |
|-------|----------|----------|---------------|
| **RAW** | Date-based incremental | 3 days (default) | `get_lookback_days()` + `build_date_cte_filter()` + `build_date_pred_filter()` |
| **BRONZE** | Hash-based incremental with date pre-filter | 3 days | `build_date_cte_filter()` + `build_hash_based_filter()` |
| **SILVER** | Hash-based incremental with date pre-filter | 3 days | `build_date_cte_filter()` + `build_hash_based_filter()` |
| **GOLD** | Incremental (merge strategy) | 3 days | `build_date_cte_filter()` + `build_hash_based_filter()` |
| **Unified EVM** | Chain-aware hash-based incremental | 3 days | `build_chain_date_cte_filter()` per chain |

---

## File Structure (Complete)

```
nextgen_dbt/models/chains/evm/{chain}/{provider}/
  raw/
    {chain}_sources.yml
    raw_{chain}_blocks.sql
    raw_{chain}_transactions.sql
    raw_{chain}_events.sql
    raw_{chain}_traces.sql                (if available)
    raw_{chain}_backfill_events.sql        (if backfill data exists - Goldsky)
    raw_{chain}_missing_events.sql         (if gap-fill data exists - Goldsky)
    schema.yml
  bronze/
    bronze_{chain}_blocks.sql
    bronze_{chain}_transactions.sql
    bronze_{chain}_events.sql
    bronze_{chain}_traces.sql             (if available)
    bronze_{chain}_backfill_events.sql     (if backfill data - view materialization)
    bronze_{chain}_missing_events.sql      (if gap-fill data - view materialization)
    schema.yml
  silver/
    silver_{chain}_blocks.sql
    silver_{chain}_transactions.sql
    silver_{chain}_events.sql
    silver_{chain}_traces.sql             (if available)
    schema.yml
  gold/
    gold_{chain}_blocks.sql
    gold_{chain}_transactions.sql
    gold_{chain}_events.sql
    gold_{chain}_traces.sql               (if available)
    schema.yml
  development_assets/
    {CHAIN}_SPECIFIC_CONDITIONALS.md       (if chain has unique patterns)
    LEGACY_FLOW_SUMMARY.md                 (if legacy implementation exists)
    sample_data/
      (provider-specific sample files)
```

---

## Common Pitfalls

### All Providers

- Forgetting `group="{chain}"` in model configs
- Schema.yml listing columns not in SQL output (phantom columns)
- Missing chain in `evm_chains_config.sql`
- Missing chain in `chains_seed.csv` (or extra comma shifting fields)
- Including immutable fields in hash (block_number, transaction_hash, timestamps)
- Not injecting chain metadata (artemis_chain_id, vm_type required)
- Skipping address normalization (ALL addresses must be `LOWER()`)
- Skipping row hashing (source_row_hash required)
- Not adding `get_lookback_days()` / `build_date_pred_filter()` for test mode in RAW and GOLD layers
- Schema misalignment causing UNION ALL failures (column order, names, types must match Ethereum exactly)

### Dune-Specific

- Not converting timezone from LA to UTC: `convert_timezone('America/Los_Angeles', 'UTC', BLOCK_TIME)`
- Using `try_to_number(VALUE_BINARY)` on hex strings (returns NULL) -- prepend `'0x' ||` first
- Forgetting to quote reserved keywords (`"FROM"`, `"TO"`, `"TYPE"`, `"HASH"`, `"INDEX"`)
- Not packing chain-specific fields into `additional_chain_metadata`
- Applying Gwei-to-Wei conversion (Dune is already in Wei -- no multiplication by 1e9)
- Not using `TX_FROM_HEX`/`TX_TO_HEX` directly in events Bronze (Dune provides these)
- Not using `BLOCK_DATE` directly (Dune provides pre-computed block date)
- Incorrect transaction type parsing (Dune provides strings like `'TxTypeLegacyTransaction'`, not numbers)

### Flipside-Specific

- Not multiplying gas prices by 1e9 (Gwei to Wei) -- this is the most common mistake
- Not computing `block_date` from `block_timestamp` (Flipside does not pre-compute)
- Not renaming `origin_from_address`/`origin_to_address` to `tx_from_address`/`tx_to_address` in events
- Not including `origin_function_signature` (Flipside provides it; Dune/Goldsky do not)
- Schema mismatch in UNION ALL due to column order differences

### Goldsky-Specific

- Not splitting comma-separated topics in Bronze
- Not handling `0x` prefix on nonce hex values in blocks
- Forgetting Silver event enrichment join (Goldsky does NOT provide tx addresses in logs)
- Not recomputing `source_row_hash` in Silver after enrichment join
- Not using `parquet_raw:column_name::type` extraction pattern in RAW
- Not handling dual hex/decimal format in value field conversion
- Not NULL-padding signature fields (r, s, v, y_parity) and access_list
- Contract address variance: some chains use `contract_address`, others use `address` -- use `coalesce(contract_address, address)`
- Not converting `log_index` to `event_index` in Bronze

---

## Troubleshooting Common Issues

### UNION ALL fails with type mismatch

**Symptom**: Error "Numeric value '00000000...' is not recognized" or column count mismatch

**Cause**: Schema not aligned with Ethereum (column order, count, or data types differ)

**Fix**: Run the schema comparison query (Phase 7). Fix data types in Bronze, fix column order in Silver/Gold.

### Nonce field causing numeric errors

**Symptom**: "Numeric value '0x...' is not recognized"

**Cause**: Nonce not converted from hex to number in Bronze

**Fix**: Check provider pattern:
- Dune: `try_to_number(NONCE, 16)` (no 0x prefix)
- Goldsky: Strip `0x` prefix first, then `try_to_number(..., 16)`

### Gas prices too high or too low

**Symptom**: Gas prices 1e9x too large (Flipside) or the comparison chain differs by 1e9

**Cause**: Wrong units (Gwei vs Wei)

**Fix**:
- Flipside: Multiply by 1e9 in Bronze (`gas_price * 1e9`)
- Dune/Goldsky: Already in Wei, no multiplication needed

### Addresses not lowercase

**Symptom**: UNION or join failures, duplicate-looking records

**Cause**: Forgot `LOWER()` in Bronze

**Fix**: Add `lower()` to ALL address fields in Bronze

### Events missing tx_from_address / tx_to_address

**Symptom**: NULL values for tx addresses in events

**Cause (Dune)**: Not using `TX_FROM_HEX`/`TX_TO_HEX` columns from Dune logs

**Cause (Goldsky)**: Forgot Silver layer join for events

**Fix (Dune)**: Use `lower(rt.TX_FROM_HEX)::varchar(16777216) as tx_from_address` in Bronze

**Fix (Goldsky)**: Join events to transactions in Silver, recompute hash

### Row counts much lower than expected

**Symptom**: Significantly fewer rows than legacy

**Cause**: Test mode too restrictive, deduplication too aggressive, or missing backfill/gap-fill data

**Fix**: Check `get_lookback_days()` / `build_date_pred_filter()` lookback_days, verify deduplication logic, check if legacy has backfill sources that need to be included

### Hash-based incremental not working

**Symptom**: Rows not updating despite source changes

**Cause**: Hash includes immutable fields or metadata columns

**Fix**: Exclude block_number, block_timestamp, transaction_hash, ingested_at, updated_at from hash. Include only mutable/correctable fields.

### Value field conversion produces NULL or wrong results

**Symptom**: `value`, `value_precise_raw` are NULL or 0

**Cause (Dune)**: Using `try_to_number(VALUE_BINARY)` without prepending `0x`

**Cause (Goldsky)**: Not handling dual hex/decimal format

**Fix (Dune)**: `try_to_number('0x' || nullif(trim(rt.VALUE_BINARY), ''), 16)`

**Fix (Goldsky)**: Try hex first, fallback to decimal:
```sql
coalesce(
    try_to_number(nullif(trim(rt.value), ''), 16),
    try_to_number(nullif(trim(rt.value), ''))
)
```

### Topics array construction fails (Goldsky)

**Symptom**: Topics are comma-separated strings in output, not arrays

**Cause**: Not splitting comma-separated topics in Bronze

**Fix**: Use `split_part(topics, ',', N)` for individual topics and `ARRAY_COMPACT(ARRAY_CONSTRUCT(...))` for the array

### SQL syntax errors with FROM/TO columns (Dune)

**Symptom**: Parse error on column references

**Cause**: `FROM` and `TO` are SQL reserved keywords in Dune data

**Fix**: Quote in RAW layer: `"FROM"::varchar(16777216) as "FROM"`. Map to `from_address` in Bronze using `_HEX` columns.

---

## Reference Materials

### Implementation Examples
- **Ethereum (Flipside)**: `nextgen_dbt/models/chains/evm/ethereum/flipside/`
- **Kaia (Dune, L1)**: `nextgen_dbt/models/chains/evm/kaia/dune/`
- **zkSync (Dune, L2)**: `nextgen_dbt/models/chains/evm/zksync/dune/`
- **Abstract (Goldsky, L2)**: `nextgen_dbt/models/chains/evm/abstract/goldsky/`
- **Celo (Goldsky, L1)**: `nextgen_dbt/models/chains/evm/celo/goldsky/`
- **Base (Flipside, L2)**: `nextgen_dbt/models/chains/evm/base/flipside/`

### Documentation
- **Schema Reference**: `documentation/overview/SCHEMA_REFERENCE.md`
- **Architecture Overview**: `documentation/overview/ARCHITECTURE.md`
- **Macro Reference**: `documentation/overview/MACROS.md`
- **Dimension Setup**: `documentation/agents/DIM_CHAINS_SETUP.md`
- **Special Cases**: `documentation/overview/SPECIAL_CASES.md` (backfill patterns, genesis transactions)
- **Schema Validation**: `documentation/migration_validation_reports/SCHEMA_VALIDATION.sql`

### Legacy Code Review
- **Legacy Staging**: `dbt/models/staging/<chain>/`
- **Dune Macros**: `macros/dune/clean_dune_events.sql`, `macros/dune/clean_dune_evm_native_token_transfers.sql`
- **Goldsky Macros**: `macros/goldsky/clean_goldsky_events_v2.sql`, `macros/goldsky/clean_goldsky_transactions.sql`, `macros/goldsky/clean_goldsky_traces.sql`
- **Chain Intricacies**: `macros/address_balances/`, `macros/standardization/decode_artemis_events.sql`
- **Stablecoin Logic**: `macros/stablecoins/agg_chain_stablecoin_transfers.sql`

### Quick Reference Commands

```bash
# Test each layer individually
dbt run --select chains.evm.{chain}.raw.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.bronze.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.silver.* --vars '{"test_mode": true}'
dbt run --select chains.evm.{chain}.gold.* --vars '{"test_mode": true}'

# Build entire chain pipeline
dbt run --select +chains.evm.{chain}.* --vars '{"test_mode": true}'

# Full refresh (if needed)
dbt run --select +chains.evm.{chain}.* --full-refresh --vars '{"test_mode": true}'

# Build unified and CORE
dbt run --select +chains.evm._all.* --vars '{"test_mode": true}'
dbt run --select +core.evm.* --vars '{"test_mode": true}'
```

---

## Estimated Time

2-4 hours per chain (after reference patterns are proven), depending on:
- Traces availability (optional, saves time if not needed)
- L1 vs L2 complexity
- Data quality issues requiring investigation
- Schema alignment debugging time
- Legacy code review (if applicable)
