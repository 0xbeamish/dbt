{{
    config(
        materialized='incremental',
        snowflake_warehouse='ETHENA',
        database='ethena',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date between '2023-11-20' and to_date(sysdate())
    )
    , usde_metrics AS (
        SELECT
            date
            , stablecoin_txns
            , stablecoin_dau
        FROM {{ ref("ez_usde_metrics") }}
    )
    , ena_fees AS (
        SELECT
            date
            , COALESCE(yf.yield_fees, 0) AS yield_fees
            , COALESCE(cf.collateral_fees, 0) AS collateral_fees
            , COALESCE(yf.other_fee_allocation, 0) AS other_fee_allocation
            , COALESCE(yf.foundation_fee_allocation, 0) + COALESCE(cf.collateral_fees, 0) AS foundation_fee_allocation
            , COALESCE(yf.staking_fee_allocation, 0) AS staking_fee_allocation
        FROM date_spine
        LEFT JOIN {{ ref("fact_ethena_yield_fees") }} yf USING (date)
        LEFT JOIN  {{ ref("fact_ethena_collateral_fees") }} cf USING (date)
    )
    , tvl AS (
        WITH total_tvl AS (
            SELECT
                COALESCE(usde.date, usdtb.date) AS date
                , COALESCE(usde.token, usdtb.token)
                , COALESCE(usdtb.tvl, 0) AS usdtb_tvl 
                , COALESCE(usde.tvl, 0) AS usde_tvl 
            FROM {{ ref("fact_usdtb_supply_tvl") }} usdtb
            FULL JOIN {{ ref("fact_usde_supply_tvl") }} usde 
                ON usde.date = usdtb.date AND LOWER(usde.token) = LOWER(usdtb.token)
            WHERE LOWER(COALESCE(usde.token, usdtb.token)) <> 'usdtb'
        )
        SELECT
            date
            , SUM(usdtb_tvl) + SUM(usde_tvl) AS tvl
        FROM total_tvl
        GROUP BY 1
    )
    , stablecoin_total_supply AS (
        WITH total_stablecoin_supply AS (
            SELECT
                COALESCE(usde.date, usdtb.date) AS date
                , COALESCE(usde.token, usdtb.token)
                , COALESCE(usdtb.usdtb_supply_native, 0) AS usdtb_supply_native 
                , COALESCE(usde.usde_supply_native, 0) AS usde_supply_native 
            FROM {{ ref("fact_usdtb_supply_tvl") }} usdtb
            FULL JOIN {{ ref("fact_usde_supply_tvl") }} usde 
                ON usde.date = usdtb.date AND LOWER(usde.token) = LOWER(usdtb.token)
            WHERE LOWER(COALESCE(usde.token, usdtb.token)) <> 'usdtb'
        )
        SELECT
            date
            , SUM(usdtb_supply_native) + SUM(usde_supply_native) AS stablecoin_total_supply
        FROM total_stablecoin_supply
        GROUP BY 1
    )
    , supply_data AS (
        SELECT *
        FROM {{ ref("fact_ethena_supply") }}
    )
    , market_data AS (
        {{ get_coingecko_metrics("ethena") }}
    )
    , sena_staked AS (
        SELECT 
            date
            , tvl AS total_staked 
            , tvl_native AS total_staked_native
        FROM {{ ref("fact_staked_ena_supply_tvl") }}
    )
    , susde_metrics AS (
        SELECT 
            date
            , apy_7d
            , apy_30d
        FROM {{ ref("fact_susde_supply_tvl") }}
    )
    , adjusted_stablecoin_supply AS (
        WITH 
            susde_tvl AS (
                SELECT
                    date
                    , tvl_native AS susde_tvl_native
                FROM {{ ref("fact_susde_supply_tvl") }}
            )
        SELECT
            sts.date
            , sts.stablecoin_total_supply - st.susde_tvl_native AS stablecoin_total_supply_adjusted
        FROM stablecoin_total_supply sts
        JOIN susde_tvl st USING (date)
    )
    , net_deposits AS (
        SELECT
            COALESCE(usde.date, usdtb.date) AS date 
            , COALESCE(SUM(usde.net_deposits), 0) + COALESCE(SUM(usdtb.net_deposits), 0) AS net_deposits
        FROM {{ ref("fact_usde_supply_tvl") }} usde
        FULL OUTER JOIN {{ ref("fact_usdtb_supply_tvl") }} usdtb ON usde.date = usdtb.date
        GROUP BY 1
    )
    , susde_revenue AS (
        SELECT 
            date
            , SUM(susde.staking_revenue) AS susde_revenue
        FROM {{ ref("fact_susde_supply_tvl") }} susde
        GROUP BY 1
    )
    , fed_funds_rates AS (
        WITH 
            latest_base AS (
                SELECT
                    source_json,
                    extraction_date
                FROM {{ source("PROD_LANDING", "raw_fedfunds") }}
                WHERE extraction_date = (SELECT max(extraction_date) FROM {{ source("PROD_LANDING", "raw_fedfunds") }})
            )
            , flattened AS (
                SELECT
                    value:"date"::string as date,
                    value:"value"::string as value,
                    latest_base.extraction_date
                FROM latest_base,
                    lateral flatten(input => parse_json(latest_base.source_json):observations) as value
            )
        SELECT
            date AS date,
            value / 100 as apy
        FROM flattened
    )
    , ff_fed_funds_rate AS (
        SELECT
            ds.date
            , LAST_VALUE(ff.apy IGNORE NULLS) OVER (ORDER BY ds.date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS fed_funds_rate
        FROM date_spine ds
        LEFT JOIN fed_funds_rates ff USING (date)   
    )

SELECT
    date_spine.date
    , 'ethena' AS artemis_id

    -- Standardized Metrics

    -- Market Data
    , market_data.price AS price
    , market_data.market_cap AS market_cap
    , market_data.fdmc AS fdmc
    , market_data.token_volume AS token_volume

    -- Usage Data
    , usde_metrics.stablecoin_dau AS stablecoin_dau
    , usde_metrics.stablecoin_dau AS dau
    , usde_metrics.stablecoin_txns AS stablecoin_txns
    , usde_metrics.stablecoin_txns AS txns
    , tvl.tvl AS stablecoin_tvl 
    , tvl.tvl AS tvl
    , sena_staked.total_staked AS total_staked
    , sena_staked.total_staked_native AS total_staked_native
    , net_deposits.net_deposits AS net_deposits

    -- Fee Data
    , ena_fees.collateral_fees AS collateral_fees
    , ena_fees.yield_fees AS yield_fees
    , ena_fees.collateral_fees + ena_fees.yield_fees AS fees
    , ena_fees.other_fee_allocation AS other_fee_allocation
    , ena_fees.foundation_fee_allocation AS foundation_fee_allocation
    , ena_fees.staking_fee_allocation AS staking_fee_allocation

    -- Financial Statements
    , 0 as passive_revenue
    , 0 AS revenue
    , susde_revenue.susde_revenue AS susde_revenue

    -- Stablecoin Data 
    , stablecoin_total_supply.stablecoin_total_supply AS stablecoin_total_supply
    , adjusted_stablecoin_supply.stablecoin_total_supply_adjusted AS stablecoin_total_supply_adjusted

    -- Supply Data
    , supply_data.circulating_supply_native AS circulating_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating AS token_turnover_circulating
    , market_data.token_turnover_fdv AS token_turnover_fdv

    -- Bespoke Data
    , susde_metrics.apy_7d AS apy_7day
    , susde_metrics.apy_30d AS apy_30day
    , ff.fed_funds_rate AS fed_funds_rate
    , (susde_metrics.apy_30d - ff.fed_funds_rate) AS fed_funds_rate_spread

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN usde_metrics USING (date)
LEFT JOIN ena_fees USING (date)
LEFT JOIN tvl USING (date)
LEFT JOIN stablecoin_total_supply USING (date)
LEFT JOIN market_data USING (date)
LEFT JOIN supply_data USING (date)
LEFT JOIN sena_staked USING (date)
LEFT JOIN susde_metrics USING (date)
LEFT JOIN adjusted_stablecoin_supply USING (date)
LEFT JOIN net_deposits USING (date)
LEFT JOIN susde_revenue USING (date)
LEFT JOIN ff_fed_funds_rate ff USING (date)
WHERE true 
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
AND date_spine.date < to_date(sysdate())
ORDER BY 1 DESC
