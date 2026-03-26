# PR 06: Gold Traces Template Macro + Migration -- 📋 PENDING

**Risk Level:** MEDIUM (modifies 17 production model files)
**Estimated Effort:** Medium (2-3 hours)
**Files Modified:** 17 Gold trace model files
**Files Created:** 1 macro
**Dependencies:** PR 02 (utility macros)
**Blocks:** None
**Status:** 📋 PENDING -- No `gold_evm_traces` macro exists.

---

## Context

Gold trace models are the **simplest** of the four asset types — they are 100% identical across all 17 chains with zero variations in the SELECT column list. The only differences are config blocks and source refs.

---

## Source Routing Rules

| Provider | Source Layer | Reason | Chains |
|----------|------------|--------|--------|
| Flipside | Bronze | Standard | arbitrum, avalanche, bsc, ethereum, optimism, polygon |
| Goldsky | Silver | Silver enriches with tx addresses + origin_function_signature | celo, hyperevm, ink, linea, plasma, unichain, worldchain |
| Dune | Bronze | Standard | kaia, monad, sei |

**Missing by design:** Abstract, Berachain, Soneium, Story, Tempo (no traces data available).

---

## Files Created

**`nextgen_dbt/macros/gold/gold_evm_traces.sql`**

```sql
{#
    gold_evm_traces(source_ref)

    Template for Gold-layer EVM trace models.
    All Gold trace models share an identical column list with no variations.

    Args:
        source_ref (string): The ref() target model name
            e.g., 'bronze_arbitrum_traces' or 'silver_ink_traces'

    Usage:
        {{ gold_evm_traces('bronze_arbitrum_traces') }}
#}

{% macro gold_evm_traces(source_ref) %}

{% set lookback_days = get_lookback_days() %}

with source_traces as (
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
    trace_index,
    from_address,
    to_address,
    input,
    output,
    type,
    identifier,
    sub_traces,
    value,
    value_precise_raw,
    value_precise,
    value_hex,
    gas,
    gas_used,
    tx_from_address,
    tx_to_address,
    origin_function_signature,
    trace_succeeded,
    error_reason,
    revert_reason,
    tx_succeeded,
    additional_chain_metadata,
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from source_traces
where {{ build_hash_based_filter(
    ['transaction_hash', 'trace_index'],
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

{% endmacro %}
```

---

## Example Migration: `gold_arbitrum_traces.sql`

**AFTER (~20 lines):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key=["transaction_hash", "trace_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "trace_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_MEDIUM',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_MEDIUM', 'NEXTGEN_ARBITRUM_2XL')],
    database="GOLD",
    schema="ARBITRUM"
) }}

-- Gold layer: EVM traces (Flipside, from Bronze)
{{ gold_evm_traces('bronze_arbitrum_traces') }}
```

---

## Complete File List

| File | Source Ref |
|------|-----------|
| `gold_arbitrum_traces.sql` | `bronze_arbitrum_traces` |
| `gold_avalanche_traces.sql` | `bronze_avalanche_traces` |
| `gold_bsc_traces.sql` | `bronze_bsc_traces` |
| `gold_ethereum_traces.sql` | `bronze_ethereum_traces` |
| `gold_optimism_traces.sql` | `bronze_optimism_traces` |
| `gold_polygon_traces.sql` | `bronze_polygon_traces` |
| `gold_celo_traces.sql` | `silver_celo_traces` |
| `gold_hyperevm_traces.sql` | `silver_hyperevm_traces` |
| `gold_ink_traces.sql` | `silver_ink_traces` |
| `gold_linea_traces.sql` | `silver_linea_traces` |
| `gold_plasma_traces.sql` | `silver_plasma_traces` |
| `gold_unichain_traces.sql` | `silver_unichain_traces` |
| `gold_worldchain_traces.sql` | `silver_worldchain_traces` |
| `gold_kaia_traces.sql` | `bronze_kaia_traces` |
| `gold_monad_traces.sql` | `bronze_monad_traces` |
| `gold_sei_traces.sql` | `bronze_sei_traces` |
| `gold_gnosis_traces.sql` | `bronze_gnosis_traces` |

---

## Verification Checklist

1. **Compile all 17 models:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt compile -s gold_arbitrum_traces gold_ink_traces gold_kaia_traces
   ```

2. **Diff compiled output** for 3 representative chains (one per provider).

3. **Verify the `unique_key` is a list:** `["transaction_hash", "trace_index"]` (not a string).

4. **Run tests:**
   ```bash
   dbt test -s gold_arbitrum_traces gold_ink_traces gold_kaia_traces
   ```

---

## What NOT To Do

1. **Do NOT add Abstract, Berachain, Soneium, Story, or Tempo.** These chains do not have traces.

2. **Do NOT change the column order.** It matches the Bronze/Silver schema exactly and is consumed by `fact_evm_traces`.

3. **Do NOT add any conditional NULL-padding.** Unlike blocks, traces have a uniform schema across all chains. There are no chain-specific field variations.

4. **Do NOT forget Gnosis.** It is easy to miss as it's a Flipside chain added later.
