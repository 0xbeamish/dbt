-- depends_on {{ ref("fact_blast_transactions_v2") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="blast",
        database="blast",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    
        group="chain_ez_metrics",
        enabled=false,)
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    fundamental_data AS ({{ get_goldsky_chain_fundamental_metrics("blast", "_v2") }})
    , defillama_data AS ({{ get_defillama_metrics("blast") }})
    , market_data AS ({{ get_coingecko_metrics("blast") }})
    , eth_price AS ({{ get_coingecko_metrics("ethereum") }})
    , contract_data AS ({{ get_contract_metrics("blast") }})
    -- NOTE, this says l1 data cost, but that's inaccurate 
    -- its both data and execution cost, but I'm following convention for now and we don't publish 
    -- this field anywhere, we only use it to derive revenue
    , expenses_data AS (
        SELECT 
            date
            , chain
            , l1_data_cost_native
            , l1_data_cost
        FROM {{ ref("fact_blast_l1_data_cost") }}
    )  -- supply side revenue and fees
    , rolling_metrics AS ({{ get_rolling_active_address_metrics("blast") }})
    , blast_dex_volumes AS (
        SELECT 
            date
            , daily_volume AS dex_volumes
            , daily_volume_adjusted AS adjusted_dex_volumes
        FROM {{ ref("fact_blast_daily_dex_volumes") }}
    )
    , premine_emissions AS (
        SELECT 
            date
            , premine_unlocks_native
            , circulating_supply_native
        FROM {{ ref("fact_blast_daily_supply_data") }}
    )
    , date_spine AS (
        SELECT date 
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(min_date) FROM (
            SELECT MIN(date) as min_date FROM fundamental_data
            UNION ALL
            SELECT MIN(date) as min_date FROM defillama_data
            UNION ALL
            SELECT MIN(date) as min_date FROM contract_data
            UNION ALL
            SELECT MIN(date) as min_date FROM expenses_data
        ))
        AND date < to_date(sysdate())
    )
SELECT
    date_spine.date AS date
    , 'blast' AS artemis_id

    -- Standardized Metrics

    -- Market Data 
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , fundamental_data.daa AS chain_dau
    , rolling_metrics.wau AS chain_wau
    , rolling_metrics.mau AS chain_mau
    , fundamental_data.daa AS dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns AS txns
    , defillama_data.tvl AS chain_tvl
    , defillama_data.tvl AS tvl
    , blast_dex_volumes.dex_volumes AS chain_spot_volume
    , blast_dex_volumes.adjusted_dex_volumes AS chain_spot_volume_adjusted

    -- Fee Data
    , fundamental_data.fees_native                                                                              
    , fundamental_data.fees_native * eth_price.price AS fees
    , (fundamental_data.fees_native * eth_price.price) / fundamental_data.txns AS chain_avg_txn_fee
    , expenses_data.l1_data_cost AS l1_fee_allocation
    , (fundamental_data.fees_native * eth_price.price) - expenses_data.l1_data_cost AS foundation_fee_allocation

    -- Financial Statements
    , 0 as passive_revenue
    , 0 as revenue
    , 0 as earnings

    -- Developer metrics
    , contract_data.weekly_contracts_deployed
    , contract_data.weekly_contract_deployers

    -- Supply Metrics
    , premine_emissions.premine_unlocks_native
    , premine_emissions.circulating_supply_native

    -- Turnover data
    , market_data.token_turnover_circulating AS token_turnover_circulating
    , market_data.token_turnover_fdv AS token_turnover_fdv

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN fundamental_data USING (date)
LEFT JOIN defillama_data USING (date)
LEFT JOIN contract_data USING (date)
LEFT JOIN expenses_data USING (date)
LEFT JOIN rolling_metrics USING (date)
LEFT JOIN blast_dex_volumes USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN eth_price USING (date)
LEFT JOIN premine_emissions USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < to_date(sysdate())
