# PR 03: Gold Events Template Macro + Migration -- 📋 PENDING

**Risk Level:** MEDIUM (modifies 22 production model files)
**Estimated Effort:** Medium (3-4 hours)
**Files Modified:** 22 Gold event model files
**Files Created:** 1 macro
**Dependencies:** PR 02 (utility macros)
**Blocks:** None (PR 08 ideally waits but touches different parts of files)
**Status:** 📋 PENDING -- No `gold_evm_events` macro exists. Gold event models still use inline SQL.

---

## Context

All 22 Gold event models across Flipside, Goldsky, and Dune providers are 99% identical. The only differences are:
1. **Config block:** `snowflake_warehouse`, `database`, `schema` (chain-specific)
2. **Source ref:** `{{ ref("bronze_<chain>_events") }}` vs `{{ ref("silver_<chain>_events") }}`
3. **Comments:** Provider-specific notes about NULL columns

The SELECT column list, WHERE clause, and overall structure are identical. This PR creates a template macro and migrates all 22 files.

---

## Source Routing Rules

Not all Gold events reference Bronze. The routing depends on provider:

| Provider | Source Layer | Reason | Chains |
|----------|------------|--------|--------|
| Flipside | Bronze | Flipside provides tx addresses in RAW | arbitrum, avalanche, bsc, ethereum, optimism, polygon, gnosis |
| Flipside (exception) | Silver | Optimism genesis transfers need Silver enrichment | optimism |
| Goldsky | Silver | Goldsky lacks tx addresses in logs; Silver joins to transactions | abstract, berachain, celo, hyperevm, ink, linea, plasma, soneium, story, tempo, unichain, worldchain |
| Dune | Bronze | Dune provides tx addresses in RAW logs | kaia, monad, sei |

**Note:** Optimism is special — it references Silver for genesis transfer handling but is otherwise identical to other Flipside chains. Check the current file to confirm routing.

---

## Files Created

**`nextgen_dbt/macros/gold/gold_evm_events.sql`**

```sql
{#
    gold_evm_events(source_ref)

    Template for Gold-layer EVM event models.
    All Gold event models share the same column list and incremental logic.
    Only the source ref differs (Bronze for Flipside/Dune, Silver for Goldsky).

    Args:
        source_ref (string): The ref() target model name
            e.g., 'bronze_arbitrum_events' or 'silver_ink_events'

    Usage (in gold_arbitrum_events.sql):
        {{ gold_evm_events('bronze_arbitrum_events') }}
#}

{% macro gold_evm_events(source_ref) %}

{% set lookback_days = get_lookback_days() %}

with source_events as (
    select * from {{ ref(source_ref) }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    tx_from_address,
    tx_to_address,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from source_events
where {{ build_hash_based_filter(
    ['transaction_hash', 'event_index'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

{% endmacro %}
```

---

## Files Modified (22 Gold Event Models)

Each file is reduced from ~60 lines to ~20 lines (config + macro call).

### Example Migration: `gold_arbitrum_events.sql`

**BEFORE (61 lines):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_MEDIUM', 'NEXTGEN_ARBITRUM_2XL')],
    database="GOLD",
    schema="ARBITRUM"
) }}

-- Gold layer: Production-grade EVM events (incremental, direct from Bronze)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    origin_function_signature,
    tx_succeeded,
    topic_data,
    tx_from_address,
    tx_to_address,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from {{ ref("bronze_arbitrum_events") }}
where {{ build_date_cte_filter(...) }}
and {{ build_hash_based_filter(...) }}
```

**AFTER (~20 lines):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_MEDIUM', 'NEXTGEN_ARBITRUM_2XL')],
    database="GOLD",
    schema="ARBITRUM"
) }}

-- Gold layer: EVM events (Flipside, from Bronze)
{{ gold_evm_events('bronze_arbitrum_events') }}
```

### Example Migration: `gold_ink_events.sql` (Goldsky, from Silver)

**AFTER:**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_INK_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_INK_SMALL', 'NEXTGEN_INK_XL')],
    database="GOLD",
    schema="INK"
) }}

-- Gold layer: EVM events (Goldsky, from Silver — tx addresses enriched via join)
{{ gold_evm_events('silver_ink_events') }}
```

---

## Complete File List

Apply the same pattern to all 22 files. The only variable per file is the `source_ref` argument:

| File | Source Ref |
|------|-----------|
| `gold_arbitrum_events.sql` | `bronze_arbitrum_events` |
| `gold_avalanche_events.sql` | `bronze_avalanche_events` |
| `gold_bsc_events.sql` | `bronze_bsc_events` |
| `gold_ethereum_events.sql` | `bronze_ethereum_events` |
| `gold_optimism_events.sql` | `silver_optimism_events` |
| `gold_polygon_events.sql` | `bronze_polygon_events` |
| `gold_gnosis_events.sql` | `bronze_gnosis_events` |
| `gold_abstract_events.sql` | `silver_abstract_events` |
| `gold_berachain_events.sql` | `silver_berachain_events` |
| `gold_celo_events.sql` | `silver_celo_events` |
| `gold_hyperevm_events.sql` | `silver_hyperevm_events` |
| `gold_ink_events.sql` | `silver_ink_events` |
| `gold_linea_events.sql` | `silver_linea_events` |
| `gold_plasma_events.sql` | `silver_plasma_events` |
| `gold_soneium_events.sql` | `silver_soneium_events` |
| `gold_story_events.sql` | `silver_story_events` |
| `gold_tempo_events.sql` | `silver_tempo_events` |
| `gold_unichain_events.sql` | `silver_unichain_events` |
| `gold_worldchain_events.sql` | `silver_worldchain_events` |
| `gold_kaia_events.sql` | `bronze_kaia_events` |
| `gold_monad_events.sql` | `bronze_monad_events` |
| `gold_sei_events.sql` | `bronze_sei_events` |

---

## Verification Checklist

1. **Compile ALL 22 models:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s tag:gold --resource-type model 2>&1 | grep -i error
   ```
   Expected: Zero errors.

2. **Diff compiled output:** For each migrated model, compare the compiled SQL before and after:
   ```bash
   # Before migration: save compiled SQL
   dbt compile -s gold_arbitrum_events && cp target/compiled/.../gold_arbitrum_events.sql /tmp/before.sql

   # After migration: save compiled SQL
   dbt compile -s gold_arbitrum_events && diff /tmp/before.sql target/compiled/.../gold_arbitrum_events.sql
   ```
   Expected: Only whitespace/comment differences. The SELECT columns and WHERE clause should be identical.

3. **Spot-check 3 representative chains:**
   - Flipside: `gold_arbitrum_events` (Bronze source)
   - Goldsky: `gold_ink_events` (Silver source)
   - Dune: `gold_kaia_events` (Bronze source)

4. **Run dbt tests:**
   ```bash
   dbt test -s gold_arbitrum_events gold_ink_events gold_kaia_events
   ```

---

## What NOT To Do

1. **Do NOT change the config blocks.** The `config()` block stays in each model file (not in the macro). Config is chain-specific and must remain per-file.

2. **Do NOT templatize the `{% set lookback_days %}` line.** It must remain at the top of each model file because dbt requires it to be available at parse time for the `config()` block's `incremental_predicates`.

3. **Do NOT remove the model files.** Each chain still needs its own `.sql` file for dbt to register it as a model. The file just becomes a thin wrapper (config + macro call).

4. **Do NOT change the source ref for any model.** The Bronze vs Silver routing was carefully established in Sessions 27-29. Use the exact `ref()` target that exists today.

5. **Do NOT add `additional_chain_metadata` handling to the macro.** The column is already in the SELECT list and passes through identically for all chains. No special handling needed.
