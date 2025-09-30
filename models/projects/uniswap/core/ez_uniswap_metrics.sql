{{
    config(
        materialized="incremental",
        snowflake_warehouse="UNISWAP_SM",
        database="uniswap",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    trading_metrics_by_pool as (
        SELECT * FROM {{ ref('fact_uniswap_v3_bsc_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_base_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_blast_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_polygon_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v2_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_arbitrum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_optimism_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_avalanche_trading_vol_fees_traders_by_pool') }}
    )
    , trading_metrics_by_date as (
        select
            trading_metrics_by_pool.date,
            sum(trading_metrics_by_pool.trading_volume) as spot_volume,
            sum(trading_metrics_by_pool.trading_fees) as fees,
            sum(trading_metrics_by_pool.unique_traders) as spot_dau,
        from trading_metrics_by_pool
        group by 1
    )
    , txns as (
        select
            date(block_timestamp) as date
            , count(distinct tx_hash) as spot_txns
        from {{ ref('ez_uniswap_dex_swaps') }}
        group by 1
    )
    , token_incentives_cte as (
        SELECT
            date,
            token_incentives_usd
        FROM {{ ref('fact_uniswap_token_incentives') }}
    )
    , treasury_usd_cte AS (
        SELECT
            date,
            SUM(treasury_usd) as treasury_usd
        FROM {{ ref('fact_uniswap_treasury_usd') }}
        GROUP BY 1
    )
    , treasury_native_cte AS(
        SELECT
            date,
            sum(treasury_native) as treasury_native,
            sum(usd_balance) as own_token_treasury
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token = 'UNI'
        GROUP BY 1
    )
    , net_treasury_cte AS (
        SELECT
            date,
            sum(usd_balance) as net_treasury_usd
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token <> 'UNI'
        GROUP BY 1
    )
    , tvl_cte AS (
        SELECT
            date,
            sum(tvl) AS tvl
        FROM {{ ref('ez_uniswap_metrics_by_chain') }}
        GROUP BY 1
    )
    , price_data_cte as ({{ get_coingecko_metrics("uniswap") }})
    , tokenholder_cte as (
        SELECT * 
        FROM {{ ref('fact_uni_tokenholder_count') }}
    )
    , supply_metrics as (
        SELECT
            date,
            max_supply,
            total_supply,
            issued_supply,
            circulating_supply
        FROM {{ ref("fact_uniswap_supply_data") }}
    )
    , net_emissions_holder_revenue as (
        WITH monthly_supply AS (
            SELECT DISTINCT
                DATE_TRUNC(MONTH, date) AS date,
                FIRST_VALUE(circulating_supply) OVER (PARTITION BY DATE_TRUNC(MONTH, date) ORDER BY date) AS circulating_supply
            FROM supply_metrics
        )
        SELECT 
            date,
            circulating_supply - LAG(circulating_supply) OVER (ORDER BY date) AS circ_supply_delta,
            (circulating_supply - LAG(circulating_supply) OVER (ORDER BY date)) * p.price AS net_emissions,
            0 - ((circulating_supply - LAG(circulating_supply) OVER (ORDER BY date)) * p.price) AS token_holder_value_accrual,
            0 AS net_emissions_to_holder_revenue
        FROM monthly_supply
        LEFT JOIN price_data_cte p USING (date)
    )
    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        where date < to_date(sysdate()) and date >= (select min(date) from trading_metrics_by_pool)
    )

SELECT
    date_spine.date
    , 'uniswap' as artemis_id

    --Market Data
    , price_data_cte.price
    , price_data_cte.market_cap as market_cap
    , price_data_cte.fdmc
    , price_data_cte.token_volume

    --Usage Data
    , trading_metrics_by_date.spot_dau
    , trading_metrics_by_date.spot_dau as dau
    , txns.spot_txns
    , txns.spot_txns as txns
    , tvl_cte.tvl
    , trading_metrics_by_date.spot_volume

    --Fee Data
    , trading_metrics_by_date.fees / price_data_cte.price as fees_native
    , trading_metrics_by_date.fees as spot_fees
    , trading_metrics_by_date.fees as fees

    --Fee Allocation
    , trading_metrics_by_date.fees as lp_fee_allocation

    --Financial Statement
    , 0 as revenue_native
    , 0 as passive_revenue
    , 0 as revenue
    , coalesce(token_incentives_usd, 0) as token_incentives
    , 0 as operating_expenses
    , coalesce(revenue, 0) - coalesce(token_incentives_usd, 0) as earnings

    -- Treasury Metrics
    , treasury_usd_cte.treasury_usd as treasury
    , treasury_native_cte.own_token_treasury as own_token_treasury
    , net_treasury_cte.net_treasury_usd as net_treasury

    -- Supply Metrics
    , supply_metrics.max_supply as max_supply_native
    , supply_metrics.total_supply as total_supply_native
    , supply_metrics.issued_supply as outstanding_supply_native
    , supply_metrics.circulating_supply as circulating_supply_native

    --Token Turnover/Other Data
    , price_data_cte.token_turnover_fdv
    , price_data_cte.token_turnover_circulating
    , tokenholder_cte.token_holder_count

    -- Bespoke Metrics
    , CASE WHEN tvl_cte.tvl = 0 THEN 0 ELSE trading_metrics_by_date.spot_volume / tvl_cte.tvl END AS capital_efficiency
    , nmt.token_holder_value_accrual
    , nmt.net_emissions_to_holder_revenue

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN trading_metrics_by_date using(date)
LEFT JOIN txns using(date)
LEFT JOIN token_incentives_cte using(date)
LEFT JOIN treasury_usd_cte using(date)
LEFT JOIN treasury_native_cte using(date)
LEFT JOIN net_treasury_cte using(date)
LEFT JOIN tvl_cte using(date)
LEFT JOIN price_data_cte using(date)
LEFT JOIN tokenholder_cte using(date)
LEFT JOIN supply_metrics using(date)
LEFT JOIN net_emissions_holder_revenue nmt using(date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())