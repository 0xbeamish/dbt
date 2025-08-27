{{
    config(
        materialized="table",
        snowflake_warehouse="PENDLE",
        database="pendle",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}

with
    swap_fees as (
        SELECT
            date
            , chain
            , SUM(fees) as swap_fees
            , SUM(supply_side_fees) as supply_side_fees
            , SUM(revenue) as swap_revenue
        FROM
            {{ ref('fact_pendle_trades') }}
        GROUP BY 1, 2
    )
    , yield_fees as (
        SELECT
            date
            , chain
            , SUM(fees) as yield_revenue
        FROM
            {{ ref('fact_pendle_yield_fees') }}
        GROUP BY 1, 2
    )
    , daus_txns as (
        SELECT
            date
            , chain
            , sum(daus) as daus
            , sum(daily_txns) as daily_txns
        FROM
            {{ ref('fact_pendle_daus_txns') }}
        GROUP BY 1, 2
    )
    , tvl as (
        SELECT
            date
            , chain
            , sum(tvl) as tvl
        FROM
            {{ref('fact_pendle_tvl_by_token_chain_version')}}
        GROUP BY 1, 2
    )
    , token_incentives_cte as (
        SELECT
            date
            , chain
            , token_incentives
            , token_incentives_native
        FROM
            {{ref('fact_pendle_token_incentives_by_chain')}}
    )
    , date_chain_spine as (
        SELECT distinct date, chain
        FROM {{ ref('dim_date_spine') }}
        CROSS JOIN (
            SELECT chain FROM swap_fees
            UNION ALL
            SELECT chain FROM tvl
            UNION ALL
            SELECT chain FROM token_incentives_cte
            UNION ALL
            SELECT chain FROM daus_txns
            UNION ALL
            SELECT chain FROM yield_fees
        )
        WHERE date between (SELECT MIN(date) FROM swap_fees) AND to_date(sysdate())
    )


SELECT
    dcs.date
    , 'pendle' as artemis_id
    , dcs.chain

    -- Standardized Metrics
    -- Usage/Sector Metrics
    , d.daus as spot_dau
    , d.daus as dau
    , d.daily_txns as spot_txns
    , d.daily_txns as txns
    , t.tvl

    -- Financial Metrics
    , yf.yield_revenue as yield_fees
    , f.swap_fees as spot_fees
    , coalesce(f.swap_fees, 0) + coalesce(yf.yield_revenue, 0) as fees
    , coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) as staking_fee_allocation
    , f.supply_side_fees as lp_fee_allocation
    
    -- Financial Statement Metrics
    , 0 as revenue
    , ti.token_incentives as token_incentives
    , revenue - token_incentives as earnings
    , coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) as staking_revenue

    -- Supply Metrics
    , ti.token_incentives as gross_emissions
    , ti.token_incentives_native as gross_emissions_native
    
FROM date_chain_spine dcs
LEFT JOIN swap_fees f USING (date, chain)
LEFT JOIN yield_fees yf USING (date, chain)
LEFT JOIN daus_txns d USING (date, chain)
LEFT JOIN token_incentives_cte ti USING (date, chain)
LEFT JOIN tvl t USING (date, chain)
WHERE TRUE
    AND dcs.date < to_date(sysdate())