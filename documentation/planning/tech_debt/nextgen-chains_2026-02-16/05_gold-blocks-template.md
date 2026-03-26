# PR 05: Gold Blocks Template Macro + Migration -- 📋 PENDING

**Risk Level:** MEDIUM-HIGH (most complex template due to NULL-padding variations)
**Estimated Effort:** Large (4-6 hours)
**Files Modified:** 20 Gold block model files (15 chains have blocks)
**Files Created:** 1 macro
**Dependencies:** PR 02 (utility macros — `get_builder_defaults`)
**Blocks:** None
**Status:** 📋 PENDING -- No `gold_evm_blocks` macro exists.

---

## Context

Gold block models are 95% identical but have chain-specific NULL-padding for fields that not all chains support. The key variations:

1. **blob_gas_used / excess_blob_gas** — Only Ethereum has real data; 13+ chains NULL-pad
2. **parent_beacon_block_root** — Only Ethereum/Optimism have real data; 7+ NULL-pad
3. **withdrawals / withdrawals_root** — Only Ethereum/Optimism have real data
4. **requests_hash** — Only Ethereum has real data
5. **total_difficulty** — Ethereum NULLs this (not in its Bronze); other Flipside chains have it
6. **builder columns** — Only Ethereum has real builder data; all others use defaults

The macro uses a config dict to control which fields are real vs NULL-padded per chain.

---

## Files Created

**`nextgen_dbt/macros/gold/gold_evm_blocks.sql`**

```sql
{#
    gold_evm_blocks(source_ref, chain_features)

    Template for Gold-layer EVM block models.
    Handles NULL-padding for chain-specific fields via chain_features config.

    Args:
        source_ref (string): The ref() target model name
        chain_features (dict): Feature flags for chain-specific fields:
            - has_blob_gas (bool): Chain has blob_gas_used/excess_blob_gas. Default: false
            - has_beacon_root (bool): Chain has parent_beacon_block_root. Default: false
            - has_withdrawals (bool): Chain has withdrawals/withdrawals_root. Default: false
            - has_requests_hash (bool): Chain has requests_hash. Default: false
            - has_total_difficulty (bool): Chain has total_difficulty. Default: true
            - has_builder_data (bool): Chain has real builder data (not defaults). Default: false

    Usage:
        {{ gold_evm_blocks('bronze_arbitrum_blocks', {}) }}
        {{ gold_evm_blocks('bronze_ethereum_blocks', {
            'has_blob_gas': true,
            'has_beacon_root': true,
            'has_withdrawals': true,
            'has_requests_hash': true,
            'has_total_difficulty': false,
            'has_builder_data': true
        }) }}
#}

{% macro gold_evm_blocks(source_ref, chain_features={}) %}

{% set lookback_days = get_lookback_days() %}

{# Feature defaults #}
{% set has_blob_gas = chain_features.get('has_blob_gas', false) %}
{% set has_beacon_root = chain_features.get('has_beacon_root', false) %}
{% set has_withdrawals = chain_features.get('has_withdrawals', false) %}
{% set has_requests_hash = chain_features.get('has_requests_hash', false) %}
{% set has_total_difficulty = chain_features.get('has_total_difficulty', true) %}
{% set has_builder_data = chain_features.get('has_builder_data', false) %}

with source_blocks as (
    select * from {{ ref(source_ref) }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
)

select
    -- Block Identity (4)
    block_number,
    block_hash,
    block_timestamp,
    block_date,
    -- Block Metrics (2)
    transaction_count,
    size,
    -- Block Producer (1)
    miner,
    -- Block Header Fields (3)
    mix_hash,
    extra_data,
    parent_hash,
    -- Gas Economics (5)
    gas_used,
    gas_limit,
    base_fee_per_gas,
    {% if has_blob_gas %}
    blob_gas_used,
    excess_blob_gas,
    {% else %}
    null::number(38,0) as blob_gas_used,
    null::number(38,0) as excess_blob_gas,
    {% endif %}
    -- PoW/Consensus (5)
    difficulty,
    {% if has_total_difficulty %}
    total_difficulty,
    {% else %}
    null::number(38,0) as total_difficulty,
    {% endif %}
    sha3_uncles,
    uncle_blocks,
    nonce,
    -- State Proofs (4)
    receipts_root,
    state_root,
    transactions_root,
    logs_bloom,
    -- Post-Merge / Modern EIPs (4)
    {% if has_beacon_root %}
    parent_beacon_block_root,
    {% else %}
    null::varchar as parent_beacon_block_root,
    {% endif %}
    {% if has_withdrawals %}
    withdrawals,
    withdrawals_root,
    {% else %}
    null::variant as withdrawals,
    null::varchar as withdrawals_root,
    {% endif %}
    {% if has_requests_hash %}
    requests_hash,
    {% else %}
    null::varchar as requests_hash,
    {% endif %}
    -- Chain-Specific Metadata (1)
    additional_chain_metadata,
    -- Builder Enrichment (4)
    {% if has_builder_data %}
    builder_name,
    builder_censors,
    builder_entity,
    builder_category,
    {% else %}
    {{ get_builder_defaults() }},
    {% endif %}
    -- Computed Metrics (1)
    block_burn,
    -- Chain Metadata (4)
    artemis_chain_id,
    chain,
    vm_type,
    source_system,
    -- Pipeline Metadata (3)
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from source_blocks
where {{ build_hash_based_filter(
    'block_number',
    hash_column='source_row_hash',
    lookback_days=lookback_days
) }}

{% endmacro %}
```

---

## Example Migrations

### Arbitrum (all defaults — no special features):

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ARBITRUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ARBITRUM_SMALL', 'NEXTGEN_ARBITRUM_XL')],
    database="GOLD",
    schema="ARBITRUM"
) }}

-- Gold layer: EVM blocks (Flipside, from Bronze)
{{ gold_evm_blocks('bronze_arbitrum_blocks') }}
```

### Ethereum (all features enabled):

```sql
{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_blocks",
    materialized="incremental",
    unique_key="block_number",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["block_number", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    database="GOLD",
    schema="ETHEREUM"
) }}

-- Gold layer: EVM blocks (Flipside, from Bronze — builder enrichment from ethereum_builder_tags)
{{ gold_evm_blocks('bronze_ethereum_blocks', {
    'has_blob_gas': true,
    'has_beacon_root': true,
    'has_withdrawals': true,
    'has_requests_hash': true,
    'has_total_difficulty': false,
    'has_builder_data': true
}) }}
```

---

## Complete File List with Feature Flags

| File | Source Ref | Feature Overrides |
|------|-----------|-------------------|
| `gold_arbitrum_blocks.sql` | `bronze_arbitrum_blocks` | `{}` (all defaults) |
| `gold_avalanche_blocks.sql` | `bronze_avalanche_blocks` | `{}` |
| `gold_bsc_blocks.sql` | `bronze_bsc_blocks` | `{}` |
| `gold_ethereum_blocks.sql` | `bronze_ethereum_blocks` | `{has_blob_gas: true, has_beacon_root: true, has_withdrawals: true, has_requests_hash: true, has_total_difficulty: false, has_builder_data: true}` |
| `gold_optimism_blocks.sql` | `bronze_optimism_blocks` | `{has_beacon_root: true, has_withdrawals: true}` |
| `gold_polygon_blocks.sql` | `bronze_polygon_blocks` | `{}` |
| `gold_gnosis_blocks.sql` | `bronze_gnosis_blocks` | `{}` |
| `gold_abstract_blocks.sql` | `bronze_abstract_blocks` | `{}` |
| `gold_berachain_blocks.sql` | `bronze_berachain_blocks` | `{}` |
| `gold_celo_blocks.sql` | `bronze_celo_blocks` | `{}` |
| `gold_hyperevm_blocks.sql` | `bronze_hyperevm_blocks` | `{}` |
| `gold_ink_blocks.sql` | `bronze_ink_blocks` | `{}` |
| `gold_linea_blocks.sql` | `bronze_linea_blocks` | `{}` |
| `gold_plasma_blocks.sql` | `bronze_plasma_blocks` | `{}` |
| `gold_story_blocks.sql` | `bronze_story_blocks` | `{}` |
| `gold_tempo_blocks.sql` | `bronze_tempo_blocks` | `{}` |
| `gold_unichain_blocks.sql` | `bronze_unichain_blocks` | `{}` |
| `gold_worldchain_blocks.sql` | `bronze_worldchain_blocks` | `{}` |
| `gold_kaia_blocks.sql` | `bronze_kaia_blocks` | `{}` |
| `gold_sei_blocks.sql` | `bronze_sei_blocks` | `{}` |

**Important:** Before migrating each file, READ the current file to verify which features it uses. The table above is based on current code analysis but should be confirmed by comparing the compiled SQL before and after.

---

## Verification Checklist

1. **Compile all 20 models and diff compiled output.** This is critical for blocks because the NULL-padding logic must match exactly.

2. **Specifically verify Ethereum:** It is the most complex file with all features enabled. The compiled SQL must have real column references (not NULLs) for blob_gas, beacon_root, withdrawals, requests_hash, and builder columns.

3. **Verify NULL types match:** Confirm that NULL-padded columns use the correct Snowflake types:
   - `null::number(38,0)` for numeric fields (blob_gas_used, excess_blob_gas, total_difficulty)
   - `null::varchar` for string fields (parent_beacon_block_root, withdrawals_root, requests_hash)
   - `null::variant` for VARIANT fields (withdrawals)

4. **Run tests on 3 chains:**
   ```bash
   dbt test -s gold_ethereum_blocks gold_arbitrum_blocks gold_ink_blocks
   ```

---

## What NOT To Do

1. **Do NOT assume all chains have the same features.** Each chain's feature flags were carefully determined during Sessions 27-29. Check the current file before migrating.

2. **Do NOT change the NULL type casts.** `null::number(38,0)` is NOT the same as `null::number`. The precision matters for schema alignment in the unified `fact_evm_blocks` model.

3. **Do NOT move builder defaults into the macro's feature flags.** The `get_builder_defaults()` macro (from PR 02) is the single source of truth for default values. The blocks macro just calls it.

4. **Do NOT add Monad or Soneium.** These chains do not have blocks models (by design — see session_context.md).

5. **Do NOT change Optimism's feature flags without checking.** Optimism has `has_beacon_root` and `has_withdrawals` but NOT `has_blob_gas` — verify before assuming.
