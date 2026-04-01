{{
    config(
        materialized="incremental",
        snowflake_warehouse="CENTRIFUGE",
        database="centrifuge",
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
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2022-03-12'
          AND date < to_date(sysdate())
    )
    , fundamental_data AS (
        SELECT
            date
            , txns
            , daa
            , fees_native
            , fees_usd
        FROM {{ ref("fact_centrifuge_fundamental_metrics") }}
    )
    , market_data AS (
        {{ get_coingecko_metrics("centrifuge-2") }}
    )
    , tokenized_metrics AS (
        SELECT
            date
            , sum(tokenized_market_cap) as tokenized_market_cap
            , sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change
        FROM {{ ref("fact_centrifuge_tokenized_metrics") }}
        group by 1
    )
    , outstanding_loans AS (
        SELECT DISTINCT
            date
            , total_outstanding_loans as lending_loans
        FROM {{ ref("fact_centrifuge_outstanding_loans") }}
    )
SELECT
    date_spine.date     
    , 'centrifuge' AS artemis_id 

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume 

    -- Usage Data
    , coalesce(fundamental_data.daa, 0) AS chain_dau
    , coalesce(fundamental_data.daa, 0) AS dau
    , coalesce(fundamental_data.txns, 0) AS chain_txns
    , coalesce(fundamental_data.txns, 0) AS txns
    , outstanding_loans.lending_loans AS lending_loans

    -- Fee Data
    , coalesce(fundamental_data.fees_native, 0) AS fees_native
    , coalesce(fundamental_data.fees_usd, 0) AS fees 
    , fundamental_data.fees_usd / fundamental_data.txns AS chain_avg_txn_fee
    , coalesce(fundamental_data.fees_usd, 0) AS l1_fee_allocation

    -- Turnover Metrics
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Tokenized Metrics
    , tokenized_metrics.tokenized_market_cap
    , tokenized_metrics.tokenized_market_cap_net_change

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING(date)
LEFT JOIN market_data USING(date)
LEFT JOIN tokenized_metrics USING(date)
LEFT JOIN outstanding_loans USING(date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())

