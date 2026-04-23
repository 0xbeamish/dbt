{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_traces",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    snowflake_warehouse='NEXTGEN_ETHEREUM_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_ETHEREUM_SMALL', 'NEXTGEN_ETHEREUM_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    database="SILVER",
    schema="ETHEREUM",
    group="ethereum"
) }}

-- Silver layer: ACTIVE for Ethereum traces (exception to the 2026-01 silver-elimination optimization).
-- Mirrors the silver_ethereum_transactions pattern: unions bronze_ethereum_traces with the
-- synthetic bronze_ethereum_genesis_traces (8,893 rows, block 0, 2015-07-29) on full-refresh only.
-- Genesis rows are immutable, so incremental runs do not re-read them — they remain preserved
-- in the historical partition.
--
-- Why this model exists:
-- fact_evm_native_transfers is capability-driven — chains with 'traces' in their
-- evm_chains_config().enabled_facts pull from fact_evm_traces as the canonical native-transfer
-- source. Ethereum's genesis block has no real trace rows anywhere (Flipside's raw traces start
-- at block 46147). Synthesizing them here keeps the downstream core/evm model free of per-chain
-- special cases.
--
-- Schema alignment:
-- bronze_ethereum_traces and bronze_ethereum_genesis_traces both output the same 38-column
-- bronze traces schema. No NULL-padding needed at this layer.

with bronze_traces as (
    select * from {{ ref("bronze_ethereum_traces") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
)

{% if not is_incremental() %}
,
bronze_genesis as (
    -- Only UNION'd on full-refresh. Genesis is immutable; once in the target it stays.
    select * from {{ ref("bronze_ethereum_genesis_traces") }}
)
{% endif %}

select * from bronze_traces
{% if not is_incremental() %}
union all
select * from bronze_genesis
{% endif %}
