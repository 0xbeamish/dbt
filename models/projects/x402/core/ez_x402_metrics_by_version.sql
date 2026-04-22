{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_version',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with aggregated as (
    select
        date
        , fraud_flag
        , COUNT(DISTINCT tx_hash) as txns
        , SUM(amount_usd) as volume
    from {{ ref('fact_x402_filtered_txns') }}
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
    from {{ ref('fact_x402_filtered_txns') }}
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
, cumulative_sellers_calc as (
    -- Running total of unique sellers over time within each version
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
{# by_version: buyers partitioned by fraud_flag — a buyer in both states is counted in each partition independently #}
, buyer_rows as (
    select date, fraud_flag, buyer_address
    from {{ ref('fact_x402_filtered_txns') }}
)
, active_buyers as (
    select date, fraud_flag, COUNT(DISTINCT buyer_address) AS active_buyers
    from buyer_rows
    group by 1, 2
)
, cumulative_buyers_calc as (
    select
        date
        , fraud_flag
        , SUM(new_buyers) OVER (PARTITION BY fraud_flag ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_buyers
    from (
        select date, fraud_flag, COUNT(*) AS new_buyers
        from (
            select date, fraud_flag, buyer_address
                , ROW_NUMBER() OVER (PARTITION BY fraud_flag, buyer_address ORDER BY date) AS rn
            from buyer_rows
        )
        where rn = 1
        group by date, fraud_flag
    )
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2025-05-01'
        and date_spine.date < to_date(sysdate())
)
, all_versions as (
    -- Get all versions (fraud_flag values) with their first activity date
    select
        fraud_flag
        , MIN(date) as first_date
    from aggregated
    group by 1
)
, date_version_spine as (
    -- Create a row for every date × version combination (starting from each version's first activity)
    select
        date_spine.date
        , all_versions.fraud_flag
    from date_spine
    cross join all_versions
    where date_spine.date >= all_versions.first_date
        and date_spine.date < to_date(sysdate())
)

select
    dvs.date
    , CASE
        WHEN dvs.fraud_flag = 1 THEN 'Gamed'
        WHEN dvs.fraud_flag = 0 THEN 'Real'
        ELSE 'Unknown'
      END AS version
    , COALESCE(aggregated.txns, 0) as txns
    , COALESCE(aggregated.volume, 0) as volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
    , COALESCE(active_sellers.active_sellers, 0) AS sellers
    , COALESCE(
        cumulative_sellers_calc.cumulative_sellers,
        LAG(cumulative_sellers_calc.cumulative_sellers) IGNORE NULLS OVER (PARTITION BY dvs.fraud_flag ORDER BY dvs.date),
        0
      ) AS cumulative_sellers
    , COALESCE(active_buyers.active_buyers, 0) AS buyers
    , COALESCE(
        cumulative_buyers_calc.cumulative_buyers,
        LAG(cumulative_buyers_calc.cumulative_buyers) IGNORE NULLS OVER (PARTITION BY dvs.fraud_flag ORDER BY dvs.date),
        0
      ) AS cumulative_buyers
from date_version_spine dvs
left join aggregated
    on dvs.date = aggregated.date
    and dvs.fraud_flag = aggregated.fraud_flag
left join active_sellers
    on dvs.date = active_sellers.date
    and dvs.fraud_flag = active_sellers.fraud_flag
left join cumulative_sellers_calc
    on dvs.date = cumulative_sellers_calc.date
    and dvs.fraud_flag = cumulative_sellers_calc.fraud_flag
left join active_buyers
    on dvs.date = active_buyers.date
    and dvs.fraud_flag = active_buyers.fraud_flag
left join cumulative_buyers_calc
    on dvs.date = cumulative_buyers_calc.date
    and dvs.fraud_flag = cumulative_buyers_calc.fraud_flag
