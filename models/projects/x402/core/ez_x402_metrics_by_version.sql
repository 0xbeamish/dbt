{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_version',
        tags=["ez_metrics", "ai_agent_enabled"],
    )
}}

with aggregated as (
    select
        date
        , fraud_flag
        , SUM(txns) as txns
        , SUM(volume) as volume
    from {{ ref('fact_x402_agg_txns') }}
    group by 1, 2
)
, qualified_sellers as (
    -- Base CTE for sellers meeting qualification criteria within each version:
    --   1. More than 2 transactions on that day (within same fraud_flag)
    --   2. At least 2 unique buyers (within same fraud_flag)
    -- This allows counting sellers for both Real (fraud_flag=0) and Gamed (fraud_flag=1) versions
    select
        date
        , fraud_flag
        , ARRAY_TO_STRING(seller_address, ',') AS seller_key
    from {{ ref('fact_x402_all_txns') }}
    WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
    group by 1, 2, 3
    having COUNT(*) > 2  -- More than 2 transactions
        AND COUNT(DISTINCT buyer_address) >= 2  -- At least 2 unique buyers
)
, active_sellers as (
    -- Count unique sellers active on each day within each version
    select
        date
        , fraud_flag
        , COUNT(DISTINCT seller_key) AS active_sellers
    from qualified_sellers
    group by 1, 2
)
, cumulative_sellers as (
    -- Running total of unique sellers over time within each version (one row per date + version)
    select
        date
        , fraud_flag
        , SUM(new_sellers) OVER (PARTITION BY fraud_flag ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_sellers
    from (
        select
            date
            , fraud_flag
            , COUNT(*) AS new_sellers
        from (
            select
                date
                , fraud_flag
                , seller_key
                , ROW_NUMBER() OVER (PARTITION BY fraud_flag, seller_key ORDER BY date) AS rn
            from qualified_sellers
        )
        where rn = 1  -- First appearance of each seller within each version
        group by date, fraud_flag  -- Aggregate to one row per date + version
    )
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2025-05-01' and to_date(sysdate())
)

select
    date_spine.date
    , CASE
        WHEN aggregated.fraud_flag = 1 THEN 'Gamed'
        WHEN aggregated.fraud_flag = 0 THEN 'Real'
        ELSE NULL
      END AS version
    , COALESCE(aggregated.txns, 0) as txns
    , COALESCE(aggregated.volume, 0) as volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
    , COALESCE(active_sellers.active_sellers, 0) AS sellers  -- Unique sellers active on a given day (>2 txns, >=2 unique buyers)
    , COALESCE(cumulative_sellers.cumulative_sellers, LAG(cumulative_sellers.cumulative_sellers) IGNORE NULLS OVER (PARTITION BY COALESCE(cumulative_sellers.fraud_flag, aggregated.fraud_flag) ORDER BY date_spine.date)) AS cumulative_sellers
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
left join active_sellers
    on date_spine.date = active_sellers.date
    and aggregated.fraud_flag = active_sellers.fraud_flag
left join cumulative_sellers
    on date_spine.date = cumulative_sellers.date
    and aggregated.fraud_flag = cumulative_sellers.fraud_flag
where aggregated.fraud_flag is not null
    and date_spine.date < to_date(sysdate())
order by date desc, version asc
