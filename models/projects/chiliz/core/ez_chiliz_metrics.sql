{{
    config(
        materialized = "incremental",
        snowflake_warehouse = "CHILIZ",
        database = "CHILIZ",
        schema = "core",
        alias = "ez_metrics",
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
        SELECT
            date
        FROM {{ ref('dim_date_spine') }}
        WHERE date between '2018-10-26' and to_date(sysdate())
    )
    , fees AS (
        SELECT
            date
            , fees_native
            , fees
        FROM {{ ref("fact_chiliz_fees") }}
    )
    , txns AS (
        SELECT
            date
            , txns
        FROM {{ ref("fact_chiliz_txns") }}
    )
    , daus AS (
        SELECT
            date
            , dau
        FROM {{ ref("fact_chiliz_dau") }}
        WHERE dau < 170000 -- There is a DQ issue with the Chiliz dau data: 2 days with > 170k DAU while the rest of the data around those days is < 1k
    )
    , burns AS (
        SELECT
            date
            , burns_native
            , revenue
        FROM {{ ref("fact_chiliz_burns") }}
    )
    , treasury AS (
        SELECT
            date
            , native_balance
            , native_balance_change
            , usd_balance
            , usd_balance_change
        FROM {{ ref("fact_chiliz_treasury") }}
    )
    , market_data AS ({{ get_coingecko_metrics("chiliz") }})
    , supply_data AS (
        SELECT
            date
            , gross_emissions_native
            , circulating_supply_native
        FROM {{ ref("fact_chiliz_supply") }}
    )

SELECT
    date_spine.date
    , 'chiliz' AS artemis_id
    
    -- Standardized Metrics
    
    -- Market Data 
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume
    
    -- Usage Data
    , daus.dau AS chain_dau
    , daus.dau
    , txns.txns AS chain_txns
    , txns.txns 
    
    -- Fee Data
    , fees.fees_native
    , fees.fees
    , fees.fees AS chain_fees
    , fees.fees * 0.65 as validator_fee_allocation -- https://web.archive.org/web/20250812213153/https://docs.chiliz.com/learn/about-staking
    , fees.fees * 0.35 as foundation_fee_allocation -- https://web.archive.org/web/20250812213153/https://docs.chiliz.com/learn/about-staking

    , burns.revenue AS burned_fee_allocation

    -- Financial Statements
    , fees.fees * 0.65 AS active_revenue -- 65%  of fees goes to validators/delegators and 35% goes to "growing the Chiliz Chain network" https://web.archive.org/web/20250812213153/https://docs.chiliz.com/learn/about-staking
    , burns.revenue AS passive_revenue -- burns are more one-off but derived from protocol fees and usage so considered passive revenue. Also they really only occured in 2021
    , active_revenue AS revenue -- 65%  of fees goes to validators/delegators and 35% goes to "growing the Chiliz Chain network" https://web.archive.org/web/20250812213153/https://docs.chiliz.com/learn/about-staking
    
    -- Treasury Data
    , treasury.usd_balance AS treasury

    -- Supply metrics
    , supply_data.gross_emissions_native
    , supply_data.gross_emissions_native * market_data.price AS gross_emissions 
    , supply_data.circulating_supply_native
    , burns.burns_native 

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fees USING (date)
LEFT JOIN txns USING (date)
LEFT JOIN daus USING (date)
LEFT JOIN burns USING (date)
LEFT JOIN treasury USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN supply_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
