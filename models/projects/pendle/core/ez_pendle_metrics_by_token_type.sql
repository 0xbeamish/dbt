{{
    config(
        materialized="table",
        snowflake_warehouse="PENDLE",
        database="pendle",
        schema="core",
        alias="ez_metrics_by_token_type",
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
        FROM
            {{ ref('fact_pendle_trades') }}
        GROUP BY 1, 2
    )
    , yield_fees as (
        SELECT
            date
            , lower(token) as token
            , SUM(fees) as yield_revenue
        FROM
            {{ ref('fact_pendle_yield_fees') }}
        GROUP BY 1, 2
    )
    , other_fees as (
        SELECT
            date
            , lower(token) as token
            , SUM(fees) as other_fees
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
        )
        WHERE date between '2022-11-28' and to_date(sysdate())
    )
, intermediate as (
    SELECT
        dts.date
        , 'pendle' as artemis_id
        , token
        , case when token ilike '%usde%'
                then 'USDe'
            when token ilike '%usd%' or token in ('frax', 'dai', 'sdai', 'usr')
                then 'Stable (ex USDe)'
            when token ilike '%eth%'
                then 'ETH'
            when token ilike '%btc%'
                then 'BTC'
            else 'Other'
            end as token_type

        -- Standardized Metrics

        -- Usage/Sector Metrics
        , t.tvl as tvl
        , f.swap_volume as spot_volume
        
        -- Financial Metrics
        , coalesce(f.swap_fees, 0) + coalesce(yf.yield_revenue, 0) + coalesce(other_fees.other_fees, 0) as fees

    FROM date_token_spine dts
    LEFT JOIN swap_fees f USING (date, token)
    LEFT JOIN yield_fees yf USING (date, token)
    LEFT JOIN tvl t USING (date, token)
    LEFT JOIN other_fees USING (date, token)
    WHERE dts.date < to_date(sysdate())
)
SELECT
    date
    , artemis_id
    , token_type

    , sum(tvl) as tvl

    , sum(spot_volume) as spot_volume

    , sum(fees) as fees

    , count(distinct case when tvl > 1e3 then token end) as distinct_tokens

FROM intermediate
GROUP BY 1, 2, 3