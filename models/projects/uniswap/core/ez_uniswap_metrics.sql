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
    trading_metrics_by_pool AS (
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
        SELECT * FROM {{ ref('fact_uniswap_v2_base_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_arbitrum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_ethereum_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_optimism_trading_vol_fees_traders_by_pool') }}
        UNION ALL
        SELECT * FROM {{ ref('fact_uniswap_v3_avalanche_trading_vol_fees_traders_by_pool') }}
    )

    , trading_metrics_by_date AS (
        SELECT
            trading_metrics_by_pool.date,
            SUM(trading_metrics_by_pool.trading_volume) AS spot_volume,
            SUM(trading_metrics_by_pool.trading_fees) AS fees,
            SUM(trading_metrics_by_pool.unique_traders) AS spot_dau,
            SUM(trading_metrics_by_pool.revenue) AS revenue,
            SUM(trading_metrics_by_pool.lp_fee_allocation) AS lp_fee_allocation
        FROM trading_metrics_by_pool
        GROUP BY 1
    )

    , txns AS (
        SELECT
            DATE(block_timestamp) AS date,
            COUNT(DISTINCT tx_hash) AS spot_txns
        FROM {{ ref('ez_uniswap_dex_swaps') }}
        GROUP BY 1
    )

    , token_incentives_cte AS (
        SELECT
            date,
            token_incentives_usd
        FROM {{ ref('fact_uniswap_token_incentives') }}
    )

    , treasury_usd_cte AS (
        SELECT
            date,
            SUM(treasury_usd) AS treasury_usd
        FROM {{ ref('fact_uniswap_treasury_usd') }}
        GROUP BY 1
    )

    , treasury_native_cte AS (
        SELECT
            date,
            SUM(treasury_native) AS treasury_native,
            SUM(usd_balance) AS own_token_treasury
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token = 'UNI'
        GROUP BY 1
    )

    , net_treasury_cte AS (
        SELECT
            date,
            SUM(usd_balance) AS net_treasury_usd
        FROM {{ ref('fact_uniswap_treasury_by_token') }}
        WHERE token <> 'UNI'
        GROUP BY 1
    )

    , tvl_cte AS (
        SELECT
            date,
            SUM(tvl) AS tvl
        FROM {{ ref('ez_uniswap_metrics_by_chain') }}
        GROUP BY 1
    )

    , price_data_cte AS ({{ get_coingecko_metrics("uniswap") }})

    , tokenholder_cte AS (
        SELECT * 
        FROM {{ ref('fact_uni_tokenholder_count') }}
    )

    , supply_metrics AS (
        SELECT
            date,
            total_daily_burns as burns_native,
            max_supply,
            total_supply,
            issued_supply,
            circulating_supply
        FROM {{ ref("fact_uniswap_supply_data") }}
    )

    , net_emissions_holder_revenue AS (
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
    
    , metrics_v4 AS (
        SELECT 
            date,
            volume,
            fees,
            dau,
            txns
        FROM {{ ref('fact_uniswap_v4_metrics') }}
    )

    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        where date < to_date(sysdate()) and date >= (select min(date) from trading_metrics_by_pool)
    )

SELECT
    date_spine.date
    , 'uniswap' AS artemis_id

    --Market Data
    , price_data_cte.price
    , price_data_cte.market_cap AS market_cap
    , price_data_cte.fdmc
    , price_data_cte.token_volume

    --Usage Data
    , COALESCE(trading_metrics_by_date.spot_dau, 0) + COALESCE(metrics_v4.dau, 0) AS spot_dau
    , COALESCE(trading_metrics_by_date.spot_dau, 0) + COALESCE(metrics_v4.dau, 0) AS dau
    , COALESCE(txns.spot_txns, 0) + COALESCE(metrics_v4.txns, 0) AS spot_txns
    , COALESCE(txns.spot_txns, 0) + COALESCE(metrics_v4.txns, 0) AS txns
    , tvl_cte.tvl AS tvl
    , COALESCE(trading_metrics_by_date.spot_volume, 0) + COALESCE(metrics_v4.volume, 0) AS spot_volume

    --Fee Data
    , (COALESCE(trading_metrics_by_date.fees, 0) + COALESCE(metrics_v4.fees, 0)) / NULLIF(price_data_cte.price, 0) AS fees_native
    , COALESCE(trading_metrics_by_date.fees, 0) + COALESCE(metrics_v4.fees, 0) AS spot_fees
    , COALESCE(trading_metrics_by_date.fees, 0) + COALESCE(metrics_v4.fees, 0) AS fees

    --Fee Allocation
    , COALESCE(trading_metrics_by_date.lp_fee_allocation, 0) + COALESCE(metrics_v4.fees, 0) AS lp_fee_allocation -- at time of writing all v4 fees go to lps
    , COALESCE(trading_metrics_by_date.revenue, 0) AS treasury_fee_allocation

    --Financial Statement
    , trading_metrics_by_date.revenue AS passive_revenue
    , trading_metrics_by_date.revenue AS revenue
    , COALESCE(token_incentives_cte.token_incentives_usd, 0) AS token_incentives
    , 0 AS operating_expenses
    , COALESCE(trading_metrics_by_date.revenue, 0) - COALESCE(token_incentives_cte.token_incentives_usd, 0) AS earnings

    --Treasury Metrics
    , treasury_usd_cte.treasury_usd AS treasury
    , treasury_native_cte.own_token_treasury AS own_token_treasury
    , net_treasury_cte.net_treasury_usd AS net_treasury

    --Supply Metrics
    , supply_metrics.max_supply AS max_supply_native
    , supply_metrics.total_supply AS total_supply_native
    , supply_metrics.issued_supply AS outstanding_supply_native
    , supply_metrics.circulating_supply AS circulating_supply_native
    , supply_metrics.burns_native AS burns_native
    , supply_metrics.burns_native * price_data_cte.price AS burns

    --Token Turnover/Other Data
    , price_data_cte.token_turnover_fdv
    , price_data_cte.token_turnover_circulating
    , tokenholder_cte.token_holder_count

    --Bespoke Metrics
    , CASE WHEN COALESCE(tvl_cte.tvl, 0) = 0 THEN 0 ELSE (COALESCE(trading_metrics_by_date.spot_volume, 0) + COALESCE(metrics_v4.volume, 0)) / tvl_cte.tvl END AS capital_efficiency
    , nmt.token_holder_value_accrual
    , nmt.net_emissions_to_holder_revenue

    --Timestamp Columns
    , SYSDATE() AS created_on
    , SYSDATE() AS modified_on

FROM date_spine
LEFT JOIN trading_metrics_by_date USING(date)
LEFT JOIN txns USING(date)
LEFT JOIN token_incentives_cte USING(date)
LEFT JOIN treasury_usd_cte USING(date)
LEFT JOIN treasury_native_cte USING(date)
LEFT JOIN net_treasury_cte USING(date)
LEFT JOIN tvl_cte USING(date)
LEFT JOIN price_data_cte USING(date)
LEFT JOIN tokenholder_cte USING(date)
LEFT JOIN supply_metrics USING(date)
LEFT JOIN net_emissions_holder_revenue nmt USING(date)
LEFT JOIN metrics_v4 USING(date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
AND date_spine.date < TO_DATE(SYSDATE())

