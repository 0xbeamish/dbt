{% set lookback_days = get_lookback_days() %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='METRICS', identifier='daily_stablecoin_metrics') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    enabled=false,
    alias="daily_stablecoin_metrics",
    materialized="incremental",
    unique_key="metric_hash",
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["block_date", "artemis_chain_id"],
    snowflake_warehouse=warehouse_size,
    database="CORE",
    schema="METRICS",
    group="metrics"
) }}

-- METRICS: Daily stablecoin metrics aggregated from labeled token transfers
--
-- GRAIN: (block_date, artemis_chain_id, contract_address, token_symbol,
--         from_category_id, from_application_id, to_category_id, to_application_id,
--         labeled_transfer_type)
--
-- SCD2 METRICS STRATEGY:
-- Each run computes metrics from vw_evm_token_transfers_labeled.
-- The metric_hash uniquely identifies each grain row.
-- On incremental runs, MERGE upserts changed metric values.
-- The metrics_version_ts and is_current fields enable SCD2-style tracking:
--   - When metrics change (due to label updates), old version gets is_current=false
--   - New version inserted with is_current=true
--   - valid_from/valid_to track when each metric version was the "truth"
--
-- For --full-refresh: Rebuilds entire table (use when categorization logic changes)
--
-- DOWNSTREAM: Breakdown views (vw_stablecoin_breakdown_*) read from this table
-- with WHERE is_current = true, providing simple GROUP BY aggregations.

with labeled_transfers as (
    select *
    from {{ ref("vw_evm_token_transfers_labeled") }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

daily_metrics as (
    select
        -- GRAIN DIMENSIONS
        block_date,
        artemis_chain_id,
        contract_address,
        token_symbol,
        coalesce(from_application_id, 'unlabeled') as from_application_id,
        coalesce(from_category_id, 'unlabeled') as from_category_id,
        coalesce(from_sub_category_id, 'unlabeled') as from_sub_category_id,
        coalesce(to_application_id, 'unlabeled') as to_application_id,
        coalesce(to_category_id, 'unlabeled') as to_category_id,
        coalesce(to_sub_category_id, 'unlabeled') as to_sub_category_id,
        labeled_transfer_type,

        -- METRICS
        sum(amount_usd) as transfer_volume_usd,
        sum(amount_native) as transfer_volume_native,
        count(*) as transfer_count,
        count(distinct transaction_hash) as unique_transactions,
        count(distinct from_address) as unique_senders,
        count(distinct to_address) as unique_receivers,

        -- SUPPLY IMPACT METRICS
        sum(case when is_supply_increase_mint then amount_usd else 0 end) as mint_volume_usd,
        sum(case when is_supply_decrease_burn then amount_usd else 0 end) as burn_volume_usd,
        sum(case when is_supply_increase_release then amount_usd else 0 end) as release_volume_usd,
        sum(case when is_supply_decrease_deposit then amount_usd else 0 end) as deposit_volume_usd

    from labeled_transfers
    group by 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11
),

metrics_with_hash as (
    select
        *,
        -- Grain hash (unique key for MERGE)
        md5(concat_ws('|',
            to_char(block_date, 'YYYY-MM-DD'),
            artemis_chain_id,
            contract_address,
            token_symbol,
            from_application_id,
            from_category_id,
            from_sub_category_id,
            to_application_id,
            to_category_id,
            to_sub_category_id,
            labeled_transfer_type
        )) as metric_hash,

        -- Value hash (detects when metric values changed)
        md5(concat_ws('|',
            coalesce(transfer_volume_usd::varchar, '0'),
            coalesce(transfer_volume_native::varchar, '0'),
            coalesce(transfer_count::varchar, '0'),
            coalesce(unique_transactions::varchar, '0'),
            coalesce(unique_senders::varchar, '0'),
            coalesce(unique_receivers::varchar, '0'),
            coalesce(mint_volume_usd::varchar, '0'),
            coalesce(burn_volume_usd::varchar, '0'),
            coalesce(release_volume_usd::varchar, '0'),
            coalesce(deposit_volume_usd::varchar, '0')
        )) as value_hash,

        current_timestamp::timestamp_ntz as computed_at
    from daily_metrics
)

select
    -- GRAIN
    block_date,
    artemis_chain_id,
    contract_address,
    token_symbol,
    from_application_id,
    from_category_id,
    from_sub_category_id,
    to_application_id,
    to_category_id,
    to_sub_category_id,
    labeled_transfer_type,

    -- METRICS
    transfer_volume_usd,
    transfer_volume_native,
    transfer_count,
    unique_transactions,
    unique_senders,
    unique_receivers,
    mint_volume_usd,
    burn_volume_usd,
    release_volume_usd,
    deposit_volume_usd,

    -- TECHNICAL
    metric_hash,
    value_hash,
    computed_at
from metrics_with_hash
