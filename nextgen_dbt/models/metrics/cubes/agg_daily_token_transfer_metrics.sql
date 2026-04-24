-- metric_hash_version: v1
{% set lookback_days = get_lookback_days(default_days=7) %}
{% set backfill_chains = var('backfill_chains', []) %}
{% set backfill_start_date = var('backfill_start_date', none) %}
{% set backfill_end_date = var('backfill_end_date', none) %}

{{ config(
    alias="daily_token_transfer_metrics",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_date_range_pred_filter(
            lookback_days,
            chains=backfill_chains,
            start_date=backfill_start_date,
            end_date=backfill_end_date
        )
    ],
    cluster_by=["block_date", "artemis_chain_id", "token_asset_class"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    full_refresh=var("allow_full_refresh_token_transfer_metrics", false),
    on_schema_change="append_new_columns",
    database="CORE",
    schema="METRICS",
    group="metrics",
    tags=["metrics", "stablecoin", "phase1", "protect_from_full_refresh"],
    contract={"enforced": true}
) }}

-- Phase 1.1 of metrics-mart v1 per documentation/plans/2026-04-22-metrics-mart-v1.md §1.1.
-- Agnostic-family transfer-metrics cube with v1 cheat filter scoping to stablecoins.
-- Detection bridge (§1.4) layers on top in a subsequent PR.

with stablecoin_transfers as (
    select *
    from {{ ref("vw_evm_token_transfers_labeled") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
      and token_asset_class = 'stablecoin'  -- v1 cheat filter; Phase 3+ expansion drops this via §1.4 detection bridge + §Expansion path
),

daily_metrics as (
    select
        block_date,
        artemis_chain_id,
        chain,
        contract_address,
        token_symbol,
        token_asset_class,
        labeled_transfer_type,

        -- amount_native is NUMBER on the labeled view; cast aggregates to FLOAT to match
        -- schema.yml data_type=float contract (FIXED vs REAL otherwise mismatches).
        sum(amount_usd) as transfer_volume_usd,
        sum(amount_native)::float as transfer_volume_native,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_increase_mint then amount_native else 0 end)::float as mint_volume_native,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_decrease_burn then amount_native else 0 end)::float as burn_volume_native,
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_increase_release then amount_native else 0 end)::float as release_volume_native,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_native else 0 end)::float as deposit_volume_native
    from stablecoin_transfers
    group by 1, 2, 3, 4, 5, 6, 7
)

select
    block_date,
    artemis_chain_id,
    chain,
    contract_address,
    token_symbol,
    token_asset_class,
    labeled_transfer_type,

    transfer_volume_usd,
    transfer_volume_native,
    transfer_count,
    unique_transactions,
    unique_senders,
    unique_receivers,
    mint_volume_usd,
    mint_volume_native,
    burn_volume_usd,
    burn_volume_native,
    release_volume_usd,
    release_volume_native,
    deposit_volume_usd,
    deposit_volume_native,

    -- Hash-key tuple: (block_date, artemis_chain_id, contract_address, token_asset_class, labeled_transfer_type) per plan §1.1 + Bolton I6.
    -- token_symbol is a display column resolved from the current SCD2 dim row and is NOT in the hash — a symbol rename would otherwise double historical rows.
    md5(concat_ws('|',
        coalesce(to_char(block_date, 'YYYY-MM-DD'), ''),
        coalesce(artemis_chain_id, ''),
        coalesce(lower(contract_address), ''),
        coalesce(token_asset_class, ''),
        coalesce(labeled_transfer_type, '')
    )) as metric_hash,

    md5(concat_ws('|',
        coalesce(transfer_volume_usd::varchar, '0'),
        coalesce(transfer_volume_native::varchar, '0'),
        coalesce(transfer_count::varchar, '0'),
        coalesce(unique_transactions::varchar, '0'),
        coalesce(unique_senders::varchar, '0'),
        coalesce(unique_receivers::varchar, '0'),
        coalesce(mint_volume_usd::varchar, '0'),
        coalesce(mint_volume_native::varchar, '0'),
        coalesce(burn_volume_usd::varchar, '0'),
        coalesce(burn_volume_native::varchar, '0'),
        coalesce(release_volume_usd::varchar, '0'),
        coalesce(release_volume_native::varchar, '0'),
        coalesce(deposit_volume_usd::varchar, '0'),
        coalesce(deposit_volume_native::varchar, '0')
    )) as value_hash,

    -- Freshness columns per plan §1.6 (populated via SELECT, not Snowflake column DEFAULT — dbt MERGE provides every column from staging).
    current_timestamp::timestamp_ntz as computed_at,
    block_date as data_through_date,
    current_timestamp::timestamp_ntz as last_loaded_at,
    {% if flags.FULL_REFRESH %}true{% else %}false{% endif %} as is_backfill_in_progress
from daily_metrics
