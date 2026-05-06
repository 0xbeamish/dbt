{{
    config(
        materialized="incremental"
        , snowflake_warehouse="AXELAR"
        , database='RESULTS'
        , schema='EZ_METRICS'
        , alias="ez_metrics"
        , incremental_strategy="merge"
        , unique_key="date"
        , on_schema_change="append_new_columns"
        , merge_update_columns=var("backfill_columns", [])
        , merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none
        , full_refresh=var("full_refresh", false)
        , group="chain_ez_metrics",
 tags=["chain_ez_metrics", "ai_agent_enabled", "production"]
        , enabled=false
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2021-12-30'
        AND date < to_date(sysdate())
    )
    , crosschain_data AS (
        SELECT
            date
            , bridge_txns
            , bridge_daa
            , volume AS bridge_volume
            , fees
        FROM {{ ref("fact_axelar_crosschain_dau_txns_fees_volume") }}
    )
    , axelar_chain_data AS (
        SELECT
            date
            , txns
            , daa as dau
        FROM {{ ref("fact_axelar_daa_txns") }}
    )
    , mints_data AS (
        SELECT
            date
            , mints
        FROM PC_DBT_DB.PROD.fact_axelar_mints
    )
    , validator_fees_data AS (
        SELECT
            date
            , validator_fees
        FROM {{ ref("fact_axelar_validator_fees") }}
    )
    , github_data AS ({{ get_github_metrics("Axelar Network") }})
    , market_data AS ({{ get_coingecko_metrics("axelar") }})
    , supply_data AS (
        SELECT
            date
            , circulatingsupply
            , maxsupply
            , total_burned_change
            , total_burned_cumulative
        FROM {{ ref("fact_axelar_supply") }}
    )
SELECT
    date_spine.date
    , 'axelar' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price AS price
    , market_data.market_cap AS market_cap
    , market_data.fdmc AS fdmc
    , market_data.token_volume AS token_volume

    -- Usage Data
    , crosschain_data.bridge_daa AS bridge_dau
    , axelar_chain_data.dau AS chain_dau
    , COALESCE(crosschain_data.bridge_daa, 0) + COALESCE(axelar_chain_data.dau, 0) AS dau
    , crosschain_data.bridge_txns
    , axelar_chain_data.txns AS chain_txns
    , COALESCE(crosschain_data.bridge_txns, 0) + COALESCE(axelar_chain_data.txns, 0) AS txns
    , crosschain_data.bridge_volume AS bridge_volume

    -- Fee Data
    , COALESCE(crosschain_data.fees / market_data.price, 0) + COALESCE(validator_fees_data.validator_fees / market_data.price, 0) AS fees_native
    , crosschain_data.fees AS bridge_fees
    , validator_fees_data.validator_fees AS chain_fees
    , COALESCE(crosschain_data.fees, 0) + COALESCE(validator_fees_data.validator_fees, 0) AS fees
    , crosschain_data.fees / crosschain_data.bridge_txns AS chain_avg_txn_fee
    , COALESCE(supply_data.total_burned_change, 0) * market_data.price AS burned_fee_allocation

    -- Financial Statements
    , COALESCE(supply_data.total_burned_change, 0) * market_data.price AS passive_revenue
    , validator_fees_data.validator_fees AS active_revenue
    , COALESCE(passive_revenue, 0) + COALESCE(active_revenue, 0) AS revenue

    -- Supply Data
    , mints_data.mints AS gross_emissions_native
    , COALESCE(supply_data.circulatingSupply, 0) AS circulating_supply_native

    -- Developer Data
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem

    -- Token Turnover Data
    , market_data.token_turnover_circulating AS token_turnover_circulating
    , market_data.token_turnover_fdv AS token_turnover_fdv


    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN crosschain_data USING (date)
LEFT JOIN axelar_chain_data USING (date)
LEFT JOIN github_data USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN validator_fees_data USING (date)
LEFT JOIN mints_data USING (date)
LEFT JOIN supply_data USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
