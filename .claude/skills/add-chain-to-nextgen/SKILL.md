---
name: add-chain-to-nextgen
description: Use when onboarding a new EVM blockchain to the nextgen dbt project, or when migrating a legacy chain from models/staging/ to the medallion architecture
---

# Add Chain to NextGen

Add an EVM chain to the nextgen medallion architecture at `nextgen_dbt/models/chains/evm/<chain>/<provider>/`.

## Arguments

```
$ARGUMENTS = <chain_name> [<provider>]
```

- `chain_name` (required): lowercase chain identifier (e.g., `monad`, `berachain`, `sonic`)
- `provider` (optional): `flipside`, `dune`, or `goldsky` — ask if not provided

## Process Overview

```dot
digraph add_chain {
    rankdir=TB;
    node [fontname="Helvetica" fontsize=10];
    edge [fontname="Helvetica" fontsize=9];

    scope [label="Step 1: Scope\nCollect inputs via menus" shape=box];
    detect [label="Auto-detect\nlegacy models?" shape=diamond];
    legacy [label="Step 3: Legacy Analysis\nTrace old models" shape=box];
    new_chain [label="Skip to Step 4" shape=box];
    prereqs [label="Step 2: Prerequisites\nSeeds, config, warehouses" shape=box];
    implement [label="Step 4: Implement Layers\nRAW → Bronze → Silver → Gold" shape=box];
    validate [label="Step 5: Validate\nCompile + UNION ALL" shape=box];
    done [label="Step 6: Done\nReport + follow-up skills" shape=box style=filled fillcolor=lightgreen];

    scope -> detect;
    detect -> legacy [label="yes"];
    detect -> new_chain [label="no"];
    legacy -> prereqs;
    new_chain -> prereqs;
    prereqs -> implement;
    implement -> validate;
    validate -> done;
}
```

---

## Step 1: Scope & Detection

### 1.1 Collect Inputs

If provider was not passed as an argument, use AskUserQuestion to collect it:

```
AskUserQuestion:
  question: "Which data provider does this chain use?"
  header: "Provider"
  options:
    - label: "Flipside"
      description: "External tables in {CHAIN}_FLIPSIDE database. Gas prices in Gwei."
    - label: "Dune"
      description: "Tables in ZKSYNC_DUNE.{CHAIN} schema. LA timezone, hex value fields."
    - label: "Goldsky"
      description: "Parquet files in LANDING_DATABASE.PROD_LANDING. JSON extraction pattern."
```

Then collect asset types:

```
AskUserQuestion:
  question: "Which asset types should be onboarded?"
  header: "Assets"
  multiSelect: true
  options:
    - label: "Blocks"
      description: "Block headers and metadata (26 Gold columns)"
    - label: "Transactions"
      description: "Transaction records (24 Gold columns)"
    - label: "Events"
      description: "Log events (27 Gold columns)"
    - label: "Traces"
      description: "Internal call traces (34 Gold columns) — not all providers have these"
```

### 1.2 Auto-Detect Legacy

Check if legacy models exist:

```bash
ls models/staging/$CHAIN/ 2>/dev/null
ls models/projects/$CHAIN/ 2>/dev/null
```

If either directory has `.sql` files, this is a **legacy migration**. Otherwise, **new chain**.

Report the detection result:

```
Detected: [NEW CHAIN | LEGACY MIGRATION]
  Chain: {chain}
  Provider: {provider}
  Asset types: blocks, transactions, events, traces
  Legacy path: {path or "none"}
```

### 1.3 Select Reference Implementation

Collect chain architecture to pick the right reference:

```
AskUserQuestion:
  question: "What is this chain's architecture?"
  header: "Architecture"
  options:
    - label: "L1"
      description: "Layer 1 blockchain (e.g., Ethereum, Kaia, Celo)"
    - label: "L2 — OP Stack"
      description: "Optimism-derived L2 (e.g., Base, Ink, Abstract)"
    - label: "L2 — ZK"
      description: "ZK rollup L2 (e.g., zkSync, Linea)"
    - label: "L2 — Other"
      description: "Other L2 architecture (e.g., Arbitrum Nitro)"
```

Map to reference implementation:

| Provider | L1 Reference | L2 Reference |
|----------|-------------|-------------|
| Flipside | `ethereum/flipside/` | `base/flipside/` |
| Dune | `kaia/dune/` | `zksync/dune/` |
| Goldsky | `celo/goldsky/` | `abstract/goldsky/` |

Present the auto-selected reference for confirmation:

```
AskUserQuestion:
  question: "Use {reference} as the reference implementation?"
  header: "Reference"
  options:
    - label: "Yes, use {reference}"
      description: "Mirror this chain's RAW/Bronze/Silver/Gold patterns"
    - label: "Use a different reference"
      description: "I'll specify which chain to use as the template"
```

Read the reference chain's RAW, Bronze, Silver, and Gold models before writing any code.

---

## Step 2: Prerequisites

All paths require these. Complete each before proceeding.

### 2.1 Chain Seed

Add a row to `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`.

See `nextgen_dbt/documentation/agents/DIM_CHAINS_SETUP.md` for the 26-field reference. Key fields:

**Identity:** `chain`, `vm_type` (evm), `chain_id_format` (eip155), `chain_id_number`, `legacy_chain_agnostic_id` (eip155:N)
**Token:** `native_token_symbol`, `native_token_decimals` (18), `gas_token_symbol`, `gas_token_decimals`, `coingecko_id`, `gas_token_coingecko_id`
**Architecture:** `chain_type` (layer-1 / layer-2), `chain_category` (smart-contracts), `tech_stack` (op-stack / zk-stack / arbitrum-nitro), `da_layer`, `settlement_chain_id`
**Flags:** `is_stablecoin_supported`, `is_bam_supported`, `is_expensive`, `is_testnet`, `is_active`
**Display:** `display_name`, `block_explorer_url`, `added_by`

### 2.2 evm_chains_config

Add entry to `nextgen_dbt/macros/config/evm_chains_config.sql`:

```python
{'name': '{chain}', 'model_ref': 'gold_{chain}', 'available_facts': ['blocks', 'events', 'traces', 'transactions'], 'enabled_facts': []}
```

Start with `enabled_facts: []`. Central enablement is a separate step (see Follow-Up Skills).

### 2.3 dbt_project.yml

Add directory config under `models.artemis_nextgen.chains.evm` in `nextgen_dbt/dbt_project.yml`:

```yaml
{chain}:
  +group: {chain}
  +tags: ["{chain}"]
  {provider}:
    raw:
      +tags: ["staging"]
      +database: RAW
      +schema: {CHAIN_UPPER}
      +materialized: incremental
    bronze:
      +tags: ["intermediate"]
      +database: BRONZE
      +schema: {CHAIN_UPPER}
      +materialized: incremental
    silver:
      +tags: ["intermediate"]
      +database: SILVER
      +schema: {CHAIN_UPPER}
      +materialized: incremental
    gold:
      +tags: ["production", "observation"]
      +database: GOLD
      +schema: {CHAIN_UPPER}
      +materialized: incremental
```

### 2.4 Group Definition

Add to `nextgen_dbt/models/_groups.yml`:

```yaml
- name: {chain}
  owner:
    name: {author}
    email: {email}
```

### 2.5 Snowflake Warehouses

Tell the user to create warehouses (Claude cannot run DDL):

```sql
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_{CHAIN_UPPER}_XL
    WITH WAREHOUSE_SIZE='XLARGE' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
CREATE WAREHOUSE IF NOT EXISTS NEXTGEN_{CHAIN_UPPER}_SMALL
    WITH WAREHOUSE_SIZE='SMALL' AUTO_SUSPEND=60 AUTO_RESUME=TRUE INITIALLY_SUSPENDED=TRUE;
```

**Gate — do not proceed until warehouses exist:**

```
AskUserQuestion:
  question: "Have the Snowflake warehouses been created?"
  header: "Warehouses"
  options:
    - label: "Yes, warehouses are ready"
      description: "NEXTGEN_{CHAIN}_SMALL and NEXTGEN_{CHAIN}_XL both exist"
    - label: "Not yet — I'll create them now"
      description: "Pause here while I run the CREATE WAREHOUSE statements"
```

If the user selects "Not yet", wait for them to confirm before proceeding to Step 3/4.

---

## Step 3: Legacy Analysis (legacy migration only)

Skip entirely for new chains.

If legacy models exist:
1. Read all models in `models/staging/{chain}/` (or `models/projects/{chain}/`)
2. Identify source definitions, chain-specific conditionals, business logic
3. Check for data quality issues: excluded transaction hashes, backfill sources, gap-fill
4. Review provider-specific legacy macros:
   - Dune: `macros/dune/clean_dune_events.sql`
   - Goldsky: `macros/goldsky/clean_goldsky_events_v2.sql`, `clean_goldsky_transactions.sql`, `clean_goldsky_traces.sql`
5. Check chain intricacy macros: `macros/address_balances/`, `macros/stablecoins/agg_chain_stablecoin_transfers.sql`
6. Document findings — what needs to carry over, what can be dropped

Key questions to resolve:
- L1 vs L2? Affects `l1_fee` handling and `additional_chain_metadata`
- Missing columns compared to reference chain?
- Chain-specific business rules?
- Known data quality issues?

---

## Step 4: Implement Layers

Build each layer in order: RAW → Bronze → Silver → Gold. Mirror the reference implementation exactly, adapting only for chain-specific differences.

### Layer Responsibilities (NON-NEGOTIABLE)

| Layer | Allowed | Forbidden |
|-------|---------|-----------|
| **RAW** | Column selection, type casting, deduplication, test mode filtering | Renames, LOWER(), calculations, transforms |
| **Bronze** | ALL transforms (LOWER, hex, renames, calculations, hashing, chain metadata) | Joins to data tables (except `gold_chains_metadata`) |
| **Silver** | Joins for enrichment, UNION operations, minimal transforms | Heavy transforms (those go in Bronze) |
| **Gold** | Thin SELECT via `gold_columns()`, test mode filtering | Transforms, joins, calculations |

### 4.1 RAW Layer

**Directory:** `raw/`
**Files:** `{chain}_sources.yml`, `raw_{chain}_{asset}.sql` per asset type, `schema.yml`

**Config pattern:**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    materialized="incremental",
    unique_key="block_timestamp::date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_timestamp')],
    database="RAW",
    schema="{CHAIN_UPPER}",
    group="{chain}"
) }}
```

**Source definitions by provider:**

Flipside:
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

Dune:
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

Goldsky:
```yaml
sources:
  - name: PROD_LANDING
    database: LANDING_DATABASE
    schema: PROD_LANDING
    tables:
      - name: raw_{chain}_blocks_parquet
      - name: raw_{chain}_transactions_parquet
      - name: raw_{chain}_logs_parquet
      - name: raw_{chain}_traces_parquet
```

**Goldsky parquet discovery** — before writing RAW models, query to discover columns:
```sql
SELECT DISTINCT f.key FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET, LATERAL FLATTEN(input => parquet_raw) f ORDER BY f.key;
SELECT parquet_raw:number, typeof(parquet_raw:number) FROM LANDING_DATABASE.PROD_LANDING.RAW_{CHAIN}_{ASSET}_PARQUET LIMIT 5;
```

**Provider extraction patterns:**

| Feature | Flipside | Dune | Goldsky |
|---------|----------|------|---------|
| Column access | Standard SQL | Quote reserved words (`"FROM"`, `"TO"`) | `parquet_raw:col::type` |
| Timestamps | Already UTC | Keep as-is (convert in Bronze) | Unix epoch → `to_timestamp()` |
| Values | Use directly | Use directly | Keep as strings |

### 4.2 Bronze Layer

**Directory:** `bronze/`
**Files:** `bronze_{chain}_{asset}.sql` per asset type, `schema.yml`

**Config pattern:**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_{asset_type}",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_{CHAIN}_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_{CHAIN}_SMALL', 'NEXTGEN_{CHAIN}_XL')],
    database="BRONZE",
    schema="{CHAIN_UPPER}",
    group="{chain}"
) }}
```

**CTE structure (all providers):**
```sql
with raw_data as (
    select * from {{ ref("raw_{chain}_{asset}") }}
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
    select *, md5(concat_ws('|', ...mutable fields...)) as source_row_hash
    from transformed
)

select * from with_hash
```

**Provider-specific transforms:**

| Transform | Flipside | Dune | Goldsky |
|-----------|----------|------|---------|
| Gas price | `* 1e9` (Gwei→Wei) | Use directly (already Wei) | `try_cast(gas_price as float)` |
| Timezone | Already UTC | `convert_timezone('America/Los_Angeles', 'UTC', block_time)` | Already UTC |
| Block date | `block_timestamp::date` | Use `block_date` directly | `block_timestamp::date` |
| Addresses | `lower(address)` | `lower(address_hex)` | `lower(address)` |
| Topics | Individual columns | Individual `_HEX` columns | Split comma-separated string |
| TX addrs in events | Rename `origin_from/to` | Use `TX_FROM_HEX/TO_HEX` | NULL pad (join in Silver) |
| Nonce (blocks) | Already numeric | `try_to_number(nonce, 16)` (no 0x) | Strip 0x, then hex→number |
| TX type | Already numeric | Parse string names to numbers | Already numeric |
| Signature (r,s,v) | Provided | NULL pad | NULL pad |

**Row hashing** — include ONLY mutable fields, exclude immutables (block_number, tx_hash, timestamps) and metadata (ingested_at, updated_at):
```sql
md5(concat_ws('|',
    coalesce(lower(from_address), ''),
    coalesce(lower(to_address), ''),
    coalesce(value::varchar, ''),
    ...
)) as source_row_hash
```

**additional_chain_metadata** — pack non-universal fields into VARIANT:
```sql
-- L2 chains:
object_construct_keep_null(
    'l1_fees', object_construct_keep_null('l1_fee', l1_fee, 'l1_gas_used', l1_gas_used, ...),
    'chain_specific', object_construct_keep_null(...)
) as additional_chain_metadata

-- L1 chains with no extra fields:
null::variant as additional_chain_metadata
```

### 4.3 Silver Layer

**Directory:** `silver/`
**Files:** `silver_{chain}_{asset}.sql` per asset type, `schema.yml`

**Most chains: disabled stubs.** Silver is only active when enrichment joins are needed.

```sql
{{ config(enabled=false, group="{chain}") }}
select * from {{ ref("bronze_{chain}_{asset}") }}
```

When Silver is disabled, Gold references Bronze directly.

**Active Silver required for:**
- **Goldsky events** — must join to `bronze_{chain}_transactions` for `tx_from_address`/`tx_to_address`
- **Goldsky traces** — same join for tx addresses
- **Genesis transactions** — UNION with genesis data (Ethereum/Flipside only)
- **Multi-source** — UNION of main + backfill + missing data sources

**Goldsky event enrichment pattern:**
```sql
select
    e.*, -- all Bronze event columns except tx_from_address, tx_to_address, source_row_hash
    lower(t.from_address)::varchar(16777216) as tx_from_address,
    lower(t.to_address)::varchar(16777216) as tx_to_address,
    md5(concat_ws('|', e.source_row_hash, coalesce(lower(t.from_address), ''), coalesce(lower(t.to_address), ''))) as source_row_hash
from bronze_events e
left join bronze_transactions t
    on e.transaction_hash = t.transaction_hash
    and e.block_number = t.block_number
```

### 4.4 Gold Layer

**Directory:** `gold/`
**Files:** `gold_{chain}_{asset}.sql` per asset type, `schema.yml`

**Gold models are views.** No incremental config, no warehouses.

```sql
{{ config(
    alias="fact_{asset_type}",
    materialized="view",
    database="GOLD",
    schema="{CHAIN_UPPER}",
    group="{chain}"
) }}

select
    {{ gold_columns('evm', '{asset_type}') }}
from {{ ref("{source_model}") }}
```

Where `{source_model}` is:
- `silver_{chain}_{asset}` if Silver is enabled for that asset
- `bronze_{chain}_{asset}` if Silver is disabled

The `gold_columns()` macro outputs the canonical column list: 26 for blocks, 24 for transactions, 27 for events, 34 for traces.

### 4.5 Schema Files

Create `schema.yml` in each layer directory. Use `/update-schema-files` to auto-generate from SQL.

Column order, data types, and names MUST match the reference chain (Ethereum) exactly.

---

## Step 5: Validate

### 5.1 Compile Check

```bash
cd ~/dbt/nextgen_dbt && source syncenv
dbt compile -s +gold_{chain}_blocks +gold_{chain}_transactions +gold_{chain}_events +gold_{chain}_traces
```

All models must compile without errors.

### 5.2 UNION ALL Compatibility

For each asset type, verify schema alignment:
```sql
SELECT * FROM GOLD.ETHEREUM.fact_transactions UNION ALL SELECT * FROM GOLD.{CHAIN_UPPER}.fact_transactions LIMIT 0;
SELECT * FROM GOLD.ETHEREUM.fact_events UNION ALL SELECT * FROM GOLD.{CHAIN_UPPER}.fact_events LIMIT 0;
SELECT * FROM GOLD.ETHEREUM.fact_blocks UNION ALL SELECT * FROM GOLD.{CHAIN_UPPER}.fact_blocks LIMIT 0;
SELECT * FROM GOLD.ETHEREUM.fact_traces UNION ALL SELECT * FROM GOLD.{CHAIN_UPPER}.fact_traces LIMIT 0;
```

Must not error. If it does, fix schema alignment in Bronze.

### 5.3 compare_to_legacy Tests (legacy migration only)

For every Gold model where a legacy `FACT_*` table exists in `PC_DBT_DB.PROD`, add a `compare_to_legacy` test. Follow Ethereum's `gold/schema.yml` as the canonical template.

```bash
dbt run --select group:{chain} --vars '{"test_mode": true}' --full-refresh
dbt test --select group:{chain} --vars '{"run_legacy_comparison": true}'
```

---

## Step 6: Done

Report what was created:

```
Chain: {chain}
Provider: {provider}
Path: nextgen_dbt/models/chains/evm/{chain}/{provider}/
Models created: {count} (RAW: N, Bronze: N, Silver: N, Gold: N)
Config: evm_chains_config.sql (enabled_facts: [])
Seeds: chains_seed.csv updated
Compilation: PASSED
```

### Follow-Up Skills

After this skill completes and the PR merges, use these in order:

1. `/enable-chain-centrally` — move fact types from `available_facts` to `enabled_facts` in `evm_chains_config.sql`
2. `/validate-chain-migration` — run full validation suite
3. `/validate-decoded-events-for-chain {chain}` — validate decoded events
4. `/validate-token-transfers-for-chain {chain}` — validate token transfers
5. `/enable-address-balances-for-chain {chain}` — turn on address balances
6. `/validate-address-balances-for-chain {chain}` — validate address balances

---

## Common Pitfalls

### All Providers
- Forgetting `group="{chain}"` in model configs
- Missing chain in `evm_chains_config.sql` or `chains_seed.csv`
- Transforms in RAW (LOWER, renames) — move to Bronze
- Including immutable fields in hash (block_number, tx_hash)
- Not injecting chain metadata (`artemis_chain_id`, `vm_type` via cross join)
- Schema misalignment causing UNION ALL failures

### Flipside
- Not multiplying gas prices by 1e9 (Gwei→Wei) — most common mistake
- Not renaming `origin_from/to_address` → `tx_from/to_address` in events
- Not computing `block_date` from `block_timestamp`

### Dune
- Not converting timezone: `convert_timezone('America/Los_Angeles', 'UTC', block_time)`
- Using `try_to_number(VALUE_BINARY)` without prepending `'0x' ||`
- Forgetting to quote reserved keywords (`"FROM"`, `"TO"`, `"TYPE"`)
- Applying Gwei→Wei conversion (Dune is already in Wei)

### Goldsky
- Not splitting comma-separated topics in Bronze
- Not handling `0x` prefix on nonce hex values
- Forgetting Silver event/trace enrichment join for tx addresses
- Not recomputing `source_row_hash` in Silver after enrichment
- Not using `parquet_raw:column::type` extraction pattern in RAW

---

## Reference Files

| File | Purpose |
|------|---------|
| `nextgen_dbt/documentation/agents/CHAIN_MIGRATION_GUIDE.md` | Detailed implementation patterns |
| `nextgen_dbt/documentation/agents/DIM_CHAINS_SETUP.md` | Chain seed 26-field reference |
| `nextgen_dbt/documentation/agents/CHAIN_EVALUATION_PROMPT.md` | Legacy analysis template |
| `nextgen_dbt/macros/config/gold_schema.sql` | Gold column definitions |
| `nextgen_dbt/macros/config/evm_chains_config.sql` | Chain registration |
| `nextgen_dbt/macros/sql_operations/build_evm_union_all_sql.sql` | Union macro |

## Reference Implementations

All at `nextgen_dbt/models/chains/evm/<chain>/<provider>/`:

| Provider | L1 | L2 |
|----------|----|----|
| Flipside | `ethereum/flipside/` | `base/flipside/` |
| Dune | `kaia/dune/` | `zksync/dune/` |
| Goldsky | `celo/goldsky/` | `abstract/goldsky/` |
