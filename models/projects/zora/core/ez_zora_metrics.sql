{{
    config(
        materialized="incremental"
        , snowflake_warehouse="ZORA"
        , database="zora"
        , schema="core"
        , alias="ez_metrics"
        , incremental_strategy="merge"
        , unique_key="date"
        , on_schema_change="append_new_columns"
        , merge_update_columns=var("backfill_columns", [])
        , merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none
        , full_refresh=var("full_refresh", false)
        , tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2023-06-13'
        AND date < to_date(sysdate())
    )
    , fundamental_data AS (
        SELECT
            date
            , txns
            , daa AS dau
            , gas_usd AS fees
            , gas AS fees_native
            , median_gas AS median_txn_fee
            , revenue
            , revenue_native
            , l1_data_cost
            , l1_data_cost_native
        FROM {{ ref("fact_zora_txns") }}
        LEFT JOIN {{ ref("fact_zora_daa") }} USING (date)
        LEFT JOIN {{ ref("fact_zora_gas_gas_usd_revenue") }} USING (date)
    )
    , github_data AS ({{ get_github_metrics("zora") }})
    , contract_data AS ({{ get_contract_metrics("zora") }})
    , defillama_data AS ({{ get_defillama_metrics("zora") }})
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("zora") }})
    , zora_dex_volumes as (
        SELECT
            date
            , daily_volume AS dex_volumes
            , daily_volume_adjusted AS adjusted_dex_volumes
        FROM {{ ref("fact_zora_daily_dex_volumes") }}
    )
    , launchpad_metrics as (
        select
            date,
            daily_active_creators,
            tokens_created,
            creator_coins_created,
            content_coins_created,
            new_creators_per_day,
            returning_creators_per_day,
            protocol_revenue_zora
        from {{ ref('fact_zora_base_launchpad_metrics') }}
    )
    , market_data AS ({{get_coingecko_metrics("zora")}})
select
    date_spine.date
    , 'zora' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.dau AS chain_dau
    , fundamental_data.dau AS dau 
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns
    , defillama_data.tvl AS chain_tvl
    , defillama_data.tvl
    , fundamental_data.median_txn_fee AS chain_median_txn_fee
    , fundamental_data.fees / fundamental_data.txns AS chain_avg_txn_fee
    , zora_dex_volumes.dex_volumes AS chain_spot_volume
    , zora_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted

    -- Cash Flow Metrics
    , fundamental_data.fees_native
    , fundamental_data.fees
    , fundamental_data.l1_data_cost AS l1_fee_allocation
    , fundamental_data.revenue AS treasury_fee_allocation

    -- Financial Statements
    , fundamental_data.revenue
    , fundamental_data.revenue AS earnings

    -- Developer Metrics
    , github_data.weekly_commits_core_ecosystem
    , github_data.weekly_commits_sub_ecosystem
    , github_data.weekly_developers_core_ecosystem
    , github_data.weekly_developers_sub_ecosystem
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Launchpad Metrics
    , launchpad_metrics.daily_active_creators
    , launchpad_metrics.tokens_created
    , launchpad_metrics.creator_coins_created
    , launchpad_metrics.content_coins_created
    , launchpad_metrics.new_creators_per_day
    , launchpad_metrics.returning_creators_per_day
    , launchpad_metrics.protocol_revenue_zora
    , launchpad_metrics.protocol_revenue_zora * coalesce(market_data.price, 0) as protocol_revenue_usd

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN github_data USING (date)
LEFT JOIN contract_data USING (date)
LEFT JOIN defillama_data USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN zora_dex_volumes USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN launchpad_metrics USING (date)
WHERE true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())

