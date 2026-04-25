{{
    config(
        materialized="table",
        snowflake_warehouse="PENDLE",
        database="pendle",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
    swap_fees as (
        SELECT
            date
            , lower(token) as token
            , SUM(fees) as swap_fees
            , SUM(fees_native) as swap_fees_native
            , SUM(supply_side_fees) as supply_side_fees
            , SUM(supply_side_fees_native) as supply_side_fees_native
            , SUM(revenue) as swap_revenue
            , SUM(revenue_native) as swap_revenue_native
            , SUM(volume) as swap_volume
            , SUM(volume_native) as swap_volume_native
            , COUNT(DISTINCT tx_hash) as spot_txns
        FROM
            {{ ref('fact_pendle_trades') }}
        GROUP BY 1, 2
    )
    , yield_fees as (
        SELECT
            date
            , lower(token) as token
            , SUM(fees_native) as yield_revenue
        FROM
            {{ ref('fact_pendle_yield_fees') }}
        GROUP BY 1, 2
    )
    , other_fees as (
        SELECT
            date
            , lower(token) as token
            , SUM(fees_native) as other_fees
        FROM
            {{ ref('fact_pendle_other_fees') }}
        GROUP BY 1, 2
    )
    , tvl as (
        SELECT
            date
            , lower(symbol) as token
            , SUM(tvl_usd) as tvl
        FROM
            {{ref('fact_pendle_tvl_by_token_and_chain')}}
        GROUP BY 1, 2
    )
    , token_incentives_cte as (
        SELECT
            date
            , lower(token) as token
            , token_incentives
        FROM
            {{ref('fact_pendle_token_incentives_by_chain')}}
    )
    , date_token_spine as (
        SELECT
            distinct
            date,
            token
        FROM dim_date_spine
        CROSS JOIN (
            SELECT distinct token
            FROM swap_fees
            UNION ALL
            SELECT distinct token
            FROM yield_fees
            UNION ALL
            SELECT distinct token
            FROM tvl
            UNION ALL
            SELECT distinct token
            FROM token_incentives_cte
        )
        WHERE date between '2022-11-28' and to_date(sysdate())
    )

SELECT
    dts.date
    , 'pendle' as artemis_id
    , upper(dts.token) as token

    -- Standardized Metrics
    -- Usage/Sector Metrics
    , t.tvl as tvl
    , f.swap_volume as spot_volume
    , f.swap_volume_native as spot_volume_native
    , f.spot_txns as spot_txns
    , f.spot_txns as txns
    
    -- Financial Metrics
    , f.swap_fees as spot_fees
    , yf.yield_revenue as yield_fees
    , other_fees.other_fees as other_fees
    , coalesce(f.swap_fees, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0) as fees
    , coalesce(f.swap_revenue, 0) + coalesce(yf.yield_revenue, 0) as staking_fee_allocation
    , f.supply_side_fees as lp_fee_allocation

    -- Financial Statement Metrics
        -- Financial Statement Metrics
    , CASE 
        WHEN dts.date < '2025-09-01'
            THEN f.swap_revenue + yf.yield_revenue + coalesce(other_fees.other_fees, 0)
            ELSE (f.swap_revenue + yf.yield_revenue + coalesce(other_fees.other_fees, 0)) * 0.8 -- As of 2025-09-01, 20% of these fees are sent to a multisig "treasury" for ops (docs + confirmed with the team)
        END as revenue
    , CASE 
        WHEN dts.date < '2025-09-01'
            THEN f.swap_revenue + yf.yield_revenue + coalesce(other_fees.other_fees, 0)
            ELSE (f.swap_revenue + yf.yield_revenue + coalesce(other_fees.other_fees, 0)) * 0.8 -- As of 2025-09-01, 20% of these fees are sent to a multisig "treasury" for ops (docs + confirmed with the team)
        END as active_revenue -- Fees to vePENDLE
    , 0 as passive_revenue -- Keeping for old revenue metric continuity
    , ti.token_incentives as token_incentives
    , revenue - token_incentives as earnings

FROM date_token_spine dts
LEFT JOIN swap_fees f
    ON dts.date = f.date
    AND dts.token = f.token
LEFT JOIN yield_fees yf
    ON dts.date = yf.date
    AND dts.token = yf.token
LEFT JOIN token_incentives_cte ti
    ON dts.date = ti.date
    AND dts.token = ti.token
LEFT JOIN tvl t
    ON dts.date = t.date
    AND dts.token = t.token
LEFT JOIN other_fees
    ON dts.date = other_fees.date
    AND dts.token = other_fees.token
WHERE dts.date < to_date(sysdate())
    AND dts.token is not null
    AND {{ filter_null_metrics(['f', 'yf', 'ti', 't', 'other_fees']) }}