{{
    config(
        materialized="incremental",
        snowflake_warehouse="SUI",
        database="sui",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2023-04-12'
        AND date < to_date(sysdate())
    )
    , fundamental_data AS (
        SELECT
            * EXCLUDE date
            , TO_TIMESTAMP_NTZ(date) AS date
        FROM {{ source('PROD_LANDING', 'ez_sui_metrics') }}
    )
    , market_data AS ({{ get_coingecko_metrics("sui") }})
    , defillama_data AS ({{ get_defillama_metrics("sui") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("sui", backfill_date) }})
    , github_data AS ({{ get_github_metrics("sui") }})
    , supply_data AS (
        SELECT
            date
            , max_supply_native
            , total_supply_native
            , foundation_owned_supply_native
            , unvested_tokens_native
            , gross_emissions_native
        FROM {{ ref("fact_sui_supply_data") }}
    )
SELECT
    date_spine.date
    , 'sui' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , fundamental_data.dau
    , fundamental_data.wau
    , fundamental_data.wau as chain_wau
    , fundamental_data.mau
    , fundamental_data.mau as chain_mau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns
    , defillama_data.tvl AS chain_tvl
    , defillama_data.tvl
    , fundamental_data.fees / fundamental_data.txns as chain_avg_txn_fee
    , defillama_data.dex_volumes AS chain_spot_volume
    , defillama_data.dex_volumes AS chain_spot_volume_adjusted -- Added to this column to maintain metric consistency across chains
    , fundamental_data.returning_users
    , fundamental_data.new_users

    -- Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees AS chain_fees
    , fundamental_data.fees
    , fundamental_data.revenue AS burned_fee_allocation

    -- Financial Statements
    , fundamental_data.revenue_native
    , fundamental_data.fees as active_revenue
    , fundamental_data.revenue as passive_revenue
    , coalesce(passive_revenue, 0) + coalesce(active_revenue, 0) as revenue

    -- Stablecoin Data
    , stablecoin_data.stablecoin_total_supply
    , stablecoin_data.stablecoin_txns
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.stablecoin_transfer_volume
    , stablecoin_data.stablecoin_tokenholder_count
    , stablecoin_data.artemis_stablecoin_txns
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_tokenholder_count
    , stablecoin_data.p2p_stablecoin_txns
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume

    -- Developer Data
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem

    -- Supply Data
    , supply_data.max_supply_native
    , supply_data.total_supply_native
    , supply_data.gross_emissions_native
    , supply_data.total_supply_native - supply_data.foundation_owned_supply_native - fundamental_data.revenue_native as outstanding_supply_native
    , supply_data.total_supply_native - supply_data.foundation_owned_supply_native - fundamental_data.revenue_native - supply_data.unvested_tokens_native as circulating_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN defillama_data USING (date)
LEFT JOIN stablecoin_data USING (date)
LEFT JOIN github_data USING (date)
LEFT JOIN supply_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
