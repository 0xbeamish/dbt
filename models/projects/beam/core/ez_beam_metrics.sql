{{
    config(
        materialized="incremental",
        snowflake_warehouse="BEAM",
        database="beam",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    fundamental_data AS (
        SELECT
            date
            , chain
            , dau
            , txns
            , fees_native
        FROM {{ ref("fact_beam_fundamental_metrics") }}
    )
    , market_data AS ({{ get_coingecko_metrics("beam-2") }})
    , defillama_data AS ({{ get_defillama_metrics("beam") }})
    , premine_unlocks AS (
        SELECT *
        FROM {{ ref("fact_beam_premine_unlocks") }}
    )
    , burns AS (
        SELECT *
        FROM {{ ref("fact_beam_burns") }}
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date < to_date(sysdate()) AND date >= '2021-10-31'
    )
select
    date_spine.date as date
    , 'beam' as artemis_id

    -- Standardized Metrics
    
    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.dau
    , fundamental_data.dau AS chain_dau
    , fundamental_data.txns
    , fundamental_data.txns AS chain_txns
    , defillama_data.tvl
    , defillama_data.tvl AS chain_tvl

    -- Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees_native * market_data.price AS fees
    , fundamental_data.fees_native * market_data.price AS chain_fees
    , fundamental_data.fees_native * market_data.price / nullif(fundamental_data.txns, 0) AS chain_avg_txn_fee
    , COALESCE(burns.burns_native, 0) * market_data.price AS burned_fee_allocation

    -- Supply Metrics
    , premine_unlocks.premine_unlocks_native
    , premine_unlocks.premine_unlocks_native - COALESCE(burns.burns_native, 0) AS net_supply_change_native
    , SUM(net_supply_change_native) OVER (ORDER BY date_spine.date) AS circulating_supply_native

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
LEFT JOIN premine_unlocks USING (date)
LEFT JOIN burns USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())