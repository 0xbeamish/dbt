
{{
    config(
        materialized='incremental',
        snowflake_warehouse='METEORA',
        database='METEORA',
        schema='core',
        alias='ez_metrics',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with dlmm_metrics as (
    select
        date,
        dlmm_spot_fees,
        tvl,
        unique_traders,
        number_of_swaps,
        trading_volume
    from {{ref('fact_meteora_dlmm_metrics')}}
)

, amm_tvl_metrics as (
    select
        date,
        SUM(tvl) as tvl
    from {{ ref('fact_meteora_amm_tvl') }}
    group by 1
)


, spot_metrics as (
    select
        date,
        unique_traders,
        number_of_swaps,
        trading_volume
    from {{ ref('fact_meteora_spot_swap_metrics') }}
)

, dbc_metrics as (
    SELECT
        date,
        coins_minted,
        graduated_tokens as tokens_graduated,
        aggregated_fdmc_usd as aggregated_fdmc,
        dau,
        spot_txns as launchpad_txns,
        spot_volume as launchpad_volumes,
        fees as launchpad_fees,
        trading_fees,
        protocol_fees,
        referral_fees
    from {{ ref('fact_meteora_dbc_metrics') }}
)

, amm_metrics as (
    select
        date,
        dau,
        spot_txns,
        spot_volume,
        volume,
        tvl,
        fees,
        trading_fees,
        protocol_fees,
        partner_fees
    from {{ ref('fact_meteora_metrics') }}
    where type = 'AMM'
)

, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2023-10-01' and to_date(sysdate())
)

select
    date_spine.date
    , 'meteora' as artemis_id

    -- Standardized Metrics
    -- Usage Metrics
    , dlmm_metrics.unique_traders as dlmm_spot_dau
    , amm_metrics.dau as amm_spot_dau
    , dbc_metrics.dau as launchpad_dau
    , coalesce(amm_metrics.dau, 0) + coalesce(dlmm_metrics.unique_traders, 0) as spot_dau
    , coalesce(amm_metrics.dau, 0) + coalesce(dlmm_metrics.unique_traders, 0) + coalesce(dbc_metrics.dau, 0) as dau
    
    , dlmm_metrics.number_of_swaps as dlmm_spot_txns
    , amm_metrics.spot_txns as amm_spot_txns
    , dbc_metrics.launchpad_txns as launchpad_txns
    , coalesce(amm_metrics.spot_txns, 0) + coalesce(dlmm_metrics.number_of_swaps, 0) as spot_txns
    , coalesce(amm_metrics.spot_txns, 0) + coalesce(dlmm_metrics.number_of_swaps, 0) + coalesce(dbc_metrics.launchpad_txns, 0) as txns
    
    , dlmm_metrics.trading_volume as dlmm_spot_volume
    , amm_metrics.spot_volume as amm_spot_volume
    , dbc_metrics.launchpad_volumes as launchpad_volumes
    , coalesce(dlmm_metrics.trading_volume, 0) + coalesce(amm_metrics.spot_volume, 0) as spot_volume
    , dlmm_metrics.tvl as dlmm_tvl
    , amm_tvl_metrics.tvl as amm_tvl
    , coalesce(dlmm_metrics.tvl, 0) + coalesce(amm_tvl_metrics.tvl, 0) as tvl

    -- Fee Metrics
    , amm_metrics.fees as amm_spot_fees
    , dlmm_metrics.dlmm_spot_fees as dlmm_spot_fees
    , dbc_metrics.launchpad_fees as launchpad_fees
    , coalesce(amm_metrics.fees, 0) + coalesce(dlmm_metrics.dlmm_spot_fees, 0) as spot_fees
    , coalesce(amm_metrics.fees, 0) + coalesce(dlmm_metrics.dlmm_spot_fees, 0) + coalesce(dbc_metrics.launchpad_fees, 0) as fees
    , (coalesce(dlmm_metrics.dlmm_spot_fees, 0) * .05) + (coalesce(amm_metrics.fees, 0) * .20) + (coalesce(dbc_metrics.protocol_fees, 0)) as treasury_fee_allocation
    , (coalesce(dlmm_metrics.dlmm_spot_fees, 0) * .95) + (coalesce(amm_metrics.fees, 0) * .80) + (coalesce(dbc_metrics.launchpad_fees - dbc_metrics.protocol_fees, 0)) as service_fee_allocation

    -- Launchpad Metrics
    , dbc_metrics.coins_minted as coins_minted
    , dbc_metrics.tokens_graduated as tokens_graduated
    , dbc_metrics.aggregated_fdmc as aggregated_fdmc

    -- Financial Statements
    , (coalesce(dlmm_metrics.dlmm_spot_fees, 0) * .05) + (coalesce(amm_metrics.fees, 0) * .20) + (coalesce(dbc_metrics.protocol_fees, 0)) as revenue

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join dlmm_metrics using(date)
left join amm_metrics using(date)
left join spot_metrics using(date)
left join dbc_metrics using(date)
left join amm_tvl_metrics using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
