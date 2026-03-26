# PR 04: Gold Transactions Template Macro + Migration -- 📋 PENDING

**Risk Level:** MEDIUM (modifies 22 production model files)
**Estimated Effort:** Medium (3-4 hours)
**Files Modified:** 22 Gold transaction model files
**Files Created:** 1 macro
**Dependencies:** PR 02 (utility macros — `extract_l1_fee`)
**Blocks:** None
**Status:** 📋 PENDING -- No `gold_evm_transactions` macro exists.

---

## Context

All 22 Gold transaction models are 98% identical. They share the same "slim" 24-column SELECT with one computed column (`l1_fee` extracted from `additional_chain_metadata`). The only differences are config blocks (warehouse/schema) and source ref (Bronze for most, Silver for Celo/Linea/Ethereum).

---

## Source Routing Rules

| Provider | Source Layer | Reason | Chains |
|----------|------------|--------|--------|
| Flipside | Bronze | Standard | arbitrum, avalanche, bsc, optimism, polygon, gnosis |
| Flipside (exception) | Silver | Ethereum genesis txns need Silver enrichment | ethereum |
| Goldsky | Bronze | Standard (most) | abstract, berachain, hyperevm, ink, plasma, soneium, story, tempo, unichain, worldchain |
| Goldsky (exception) | Silver | Celo L1 txns, Linea receipts join | celo, linea |
| Dune | Bronze | Standard | kaia, monad, sei |

---

## Files Created

**`nextgen_dbt/macros/gold/gold_evm_transactions.sql`**

```sql
{#
    gold_evm_transactions(source_ref)

    Template for Gold-layer EVM transaction models ("slim" 24-column schema).
    Extracts l1_fee from additional_chain_metadata for L2 economics.

    Args:
        source_ref (string): The ref() target model name
            e.g., 'bronze_arbitrum_transactions' or 'silver_celo_transactions'

    Usage:
        {{ gold_evm_transactions('bronze_arbitrum_transactions') }}
#}

{% macro gold_evm_transactions(source_ref) %}

{% set lookback_days = get_lookback_days() %}

with source_transactions as (
    select * from {{ ref(source_ref) }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    -- Core (15 cols)
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    from_address,
    to_address,
    origin_function_signature,
    value,
    tx_fee,
    tx_succeeded,
    gas_used,
    effective_gas_price,
    transaction_index,
    chain,
    artemis_chain_id,
    -- Extended (5 cols)
    tx_type,
    gas_price,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    value_precise_raw,
    -- Selectively unpacked from additional_chain_metadata (NULL for L1 chains)
    {{ extract_l1_fee() }} as l1_fee,
    -- Transaction calldata
    input_data,
    -- Operational (incremental efficiency)
    ingested_at,
    source_row_hash
from source_transactions
where {{ build_hash_based_filter(
    'transaction_hash',
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

{% endmacro %}
```

---

## Example Migration: `gold_arbitrum_transactions.sql`

**BEFORE (64 lines):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    ...
) }}

with bronze_transactions as (
    select * from {{ ref("bronze_arbitrum_transactions") }}
    where {{ build_date_cte_filter(...) }}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    from_address,
    to_address,
    origin_function_signature,
    value,
    tx_fee,
    tx_succeeded,
    gas_used,
    effective_gas_price,
    transaction_index,
    chain,
    artemis_chain_id,
    tx_type,
    gas_price,
    max_fee_per_gas,
    max_priority_fee_per_gas,
    value_precise_raw,
    additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee,
    input_data,
    ingested_at,
    source_row_hash
from bronze_transactions
where {{ build_hash_based_filter(...) }}
```

**AFTER (~20 lines):**
```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="transaction_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_SMALL', 'NEXTGEN_ARBITRUM_XL')],
    database="GOLD",
    schema="ARBITRUM"
) }}

-- Gold layer: Slim EVM transactions (Flipside, from Bronze)
{{ gold_evm_transactions('bronze_arbitrum_transactions') }}
```

---

## Complete File List

| File | Source Ref |
|------|-----------|
| `gold_arbitrum_transactions.sql` | `bronze_arbitrum_transactions` |
| `gold_avalanche_transactions.sql` | `bronze_avalanche_transactions` |
| `gold_bsc_transactions.sql` | `bronze_bsc_transactions` |
| `gold_ethereum_transactions.sql` | `silver_ethereum_transactions` |
| `gold_optimism_transactions.sql` | `bronze_optimism_transactions` |
| `gold_polygon_transactions.sql` | `bronze_polygon_transactions` |
| `gold_gnosis_transactions.sql` | `bronze_gnosis_transactions` |
| `gold_abstract_transactions.sql` | `bronze_abstract_transactions` |
| `gold_berachain_transactions.sql` | `bronze_berachain_transactions` |
| `gold_celo_transactions.sql` | `silver_celo_transactions` |
| `gold_hyperevm_transactions.sql` | `bronze_hyperevm_transactions` |
| `gold_ink_transactions.sql` | `bronze_ink_transactions` |
| `gold_linea_transactions.sql` | `silver_linea_transactions` |
| `gold_plasma_transactions.sql` | `bronze_plasma_transactions` |
| `gold_soneium_transactions.sql` | `bronze_soneium_transactions` |
| `gold_story_transactions.sql` | `bronze_story_transactions` |
| `gold_tempo_transactions.sql` | `bronze_tempo_transactions` |
| `gold_unichain_transactions.sql` | `bronze_unichain_transactions` |
| `gold_worldchain_transactions.sql` | `bronze_worldchain_transactions` |
| `gold_kaia_transactions.sql` | `bronze_kaia_transactions` |
| `gold_monad_transactions.sql` | `bronze_monad_transactions` |
| `gold_sei_transactions.sql` | `bronze_sei_transactions` |

---

## Verification Checklist

1. **Compile all 22 models:**
   ```bash
   cd ~/dbt/nextgen_dbt && source syncenv
   dbt ls -s +fact_evm_transactions --resource-type model | grep gold_ | xargs -I{} dbt compile -s {}
   ```

2. **Diff compiled output** for 3 representative chains:
   - Flipside: `gold_arbitrum_transactions` (Bronze)
   - Goldsky: `gold_linea_transactions` (Silver — receipts join)
   - Dune: `gold_kaia_transactions` (Bronze)

3. **Verify `l1_fee` extraction:** Check compiled SQL for an L2 chain (e.g., Arbitrum):
   ```sql
   -- Should compile to:
   additional_chain_metadata:l1_settlement_data:l1_fee::float as l1_fee
   ```

4. **Run tests:**
   ```bash
   dbt test -s gold_arbitrum_transactions gold_linea_transactions gold_kaia_transactions
   ```

---

## What NOT To Do

1. **Do NOT change the unique_key from `"transaction_hash"` (string) to a list.** Transactions use a single-column unique key, unlike events which use `["transaction_hash", "event_index"]`.

2. **Do NOT add `updated_at` to the SELECT.** Gold transactions are "slim" — they intentionally exclude `updated_at`, `vm_type`, `source_system`. This is by design.

3. **Do NOT change the source ref for Ethereum.** It correctly references Silver (not Bronze) due to genesis transaction enrichment.

4. **Do NOT add Celo/Linea to the "Bronze" list.** Both correctly reference Silver for enrichment reasons (Celo: L1 txns, Linea: receipts join).
