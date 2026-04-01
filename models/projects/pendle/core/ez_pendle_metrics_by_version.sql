{{
    config(
        materialized="table",
        snowflake_warehouse="PENDLE",
        database="pendle",
        schema="core",
        alias="ez_metrics_by_version",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with 
    tvl as (
        select 
            date
            , version
            , sum(tvl) as tvl
        from {{ ref('fact_pendle_tvl_by_token_chain_version') }}
        group by 1, 2
    )
    , swap_fees as (
        SELECT
            date
            , lower(order_type) as version
            , SUM(fees) as swap_fees
            , SUM(supply_side_fees) as supply_side_fees
            , SUM(revenue) as swap_revenue
            , SUM(volume) as swap_volume
        FROM
        {{ ref('fact_pendle_trades') }}
        GROUP BY 1, 2
    )
    , yield_fees as (
        SELECT
            date
            , 'yield' as version
            , SUM(fees) as yield_revenue
        FROM
            {{ ref('fact_pendle_yield_fees') }}
        GROUP BY 1
    )
    , other_fees as (
        SELECT
            date
            , 'other' as version
            , SUM(fees) as other_fees
        FROM
            {{ ref('fact_pendle_other_fees') }}
        GROUP BY 1
    )
    , date_version_spine as (
        SELECT
            date,
            version
        FROM {{ref('dim_date_spine')}}
        CROSS JOIN (
            SELECT distinct version
            FROM swap_fees
            UNION ALL
            SELECT distinct version
            FROM yield_fees
            UNION ALL
            SELECT distinct version
            FROM tvl
            UNION ALL
            SELECT distinct version
            FROM other_fees
        )
        WHERE date between '2021-04-28' and to_date(sysdate())
    )

SELECT
    dvs.date
    , dvs.version
    , tvl.tvl
    , coalesce(f.swap_fees, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0) as fees
FROM date_version_spine dvs
LEFT JOIN swap_fees f USING (date, version)
LEFT JOIN yield_fees yf USING (date, version)
LEFT JOIN tvl USING (date, version)
LEFT JOIN other_fees USING (date, version)
WHERE dvs.date < to_date(sysdate())
