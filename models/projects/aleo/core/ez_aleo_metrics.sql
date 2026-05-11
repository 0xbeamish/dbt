{{
    config(
        materialized="incremental",
        snowflake_warehouse="ALEO",
        database='RESULTS',
        schema='EZ_METRICS',
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    aleo_metrics as (
        select
            date
            , txns
            , public_txns
            , private_txns
            , dau
            , fees_native
            , token_incentives_native
            , new_users
            , new_returning_users_ratio
            , private_transfer_volume_native
            , inflow
            , outflow
            , bridge_volume
            , active_contracts
            , deployed_contracts
        from {{ ref('fact_aleo_fundamental_data') }}
    )
    , weekly_contracts AS (
    SELECT
        date,
        deployed_contracts,
        DATEADD(
            day,
            5 - DAYOFWEEK(date),
            date
        ) AS week_end_friday
    FROM aleo_metrics
    )
    , weekly_rollup AS (
        SELECT
            week_end_friday AS date,
            SUM(deployed_contracts) AS weekly_contracts_deployed
        FROM weekly_contracts
        GROUP BY week_end_friday
    )
    , market_data as ({{ get_coingecko_metrics("aleo") }})
    , supply_data as (
        SELECT
            date
            , 1500000000 + SUM(token_incentives_native) OVER (ORDER BY date) as total_supply_native
        FROM aleo_metrics
    )
    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        where date >= (select min(date) from aleo_metrics) and date < to_date(sysdate())
    )

select
    date_spine.date
    , 'aleo' as artemis_id

    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , aleo_metrics.txns as chain_txns
    , aleo_metrics.txns
    , aleo_metrics.dau as chain_dau
    , aleo_metrics.dau
    , aleo_metrics.active_contracts
    , weekly_rollup.weekly_contracts_deployed
    -- Fee Data
    , aleo_metrics.fees_native as chain_fees_native
    , aleo_metrics.fees_native as fees_native
    , aleo_metrics.fees_native * market_data.price as chain_fees
    , aleo_metrics.fees_native * market_data.price as fees
    , (aleo_metrics.fees_native * market_data.price) / NULLIF(aleo_metrics.txns, 0) as chain_avg_txn_fee

    -- Financial Statements
    , 0 as passive_revenue
    , aleo_metrics.fees_native * market_data.price as active_revenue
    , aleo_metrics.fees_native * market_data.price as revenue
    , aleo_metrics.token_incentives_native * market_data.price as token_incentives
    , revenue - token_incentives as earnings

    -- Emissions Data
    , aleo_metrics.token_incentives_native as gross_emissions_native
    , aleo_metrics.token_incentives_native * market_data.price as gross_emissions

    -- Supply Data
    , supply_data.total_supply_native
    , market_data.market_cap / market_data.price as circulating_supply_native

    -- Bespoke Data
    , aleo_metrics.public_txns as public_txns
    , aleo_metrics.private_txns as private_txns
    , aleo_metrics.private_transfer_volume_native * market_data.price as private_transfer_volume
    , aleo_metrics.new_users as new_users
    , aleo_metrics.new_returning_users_ratio as new_returning_users_ratio

    -- Bridge Data (already USD — sourced from stablecoin mint_public/burn_public).
    -- inflow / outflow / bridge_volume match the repo-wide chain ez_metrics
    -- convention (Optimism, CCTP, Arbitrum, Stargate). Net flow can be
    -- computed downstream as (inflow - outflow); running sum ≈ bridged TVL.
    , aleo_metrics.inflow as inflow
    , aleo_metrics.outflow as outflow
    , aleo_metrics.bridge_volume as bridge_volume

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join aleo_metrics using (date)
left join market_data using (date)
left join weekly_rollup using (date)
left join supply_data using (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())
