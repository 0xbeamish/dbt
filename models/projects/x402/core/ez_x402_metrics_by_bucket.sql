{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_bucket',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

with aggregated as (
    select
        date
        , category || ' (' || INITCAP(chain) || ')' as category_chain
        , COUNT(DISTINCT tx_hash) as txns
        , SUM(amount_usd) as volume
        , COUNT(DISTINCT CASE WHEN fraud_flag = 0 THEN tx_hash END) AS real_txns
        , COUNT(DISTINCT CASE WHEN fraud_flag = 1 THEN tx_hash END) AS gamed_txns
        , SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume
        , SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END) AS gamed_volume
    from {{ ref('fact_x402_filtered_txns') }}
    group by date, category, chain
)
, qualified_sellers AS (
    -- Base CTE for sellers meeting qualification criteria within each bucket (category + chain):
    --   1. More than 2 real (non-gamed) transactions on that day
    --   2. At least 2 unique buyers (each with at least one real txn)
    SELECT
        date
        , category || ' (' || INITCAP(chain) || ')' AS category_chain
        , ARRAY_TO_STRING(seller_address, ',') AS seller_key
    FROM {{ ref('fact_x402_filtered_txns') }}
    WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
        AND fraud_flag = 0  -- Only count real (non-gamed) transactions
    GROUP BY date, category, chain, seller_address
    HAVING COUNT(*) > 2  -- More than 2 real transactions
        AND COUNT(DISTINCT buyer_address) >= 2  -- At least 2 unique buyers
)
, active_sellers AS (
    -- Count unique sellers active on each day within each bucket
    SELECT
        date
        , category_chain
        , COUNT(DISTINCT seller_key) AS active_sellers
    FROM qualified_sellers
    GROUP BY 1, 2
)
, cumulative_sellers_calc AS (
    -- Running total of unique sellers over time within each bucket
    SELECT
        date
        , category_chain
        , SUM(new_sellers) OVER (PARTITION BY category_chain ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_sellers
    FROM (
        SELECT
            date
            , category_chain
            , COUNT(*) AS new_sellers
        FROM (
            SELECT
                date
                , category_chain
                , seller_key
                , ROW_NUMBER() OVER (PARTITION BY category_chain, seller_key ORDER BY date) AS rn
            FROM qualified_sellers
        )
        WHERE rn = 1  -- First appearance of each seller within each bucket
        GROUP BY date, category_chain  -- Aggregate to one row per date + bucket
    )
)
, buyer_rows AS (
    SELECT date, category || ' (' || INITCAP(chain) || ')' AS category_chain, buyer_address
    FROM {{ ref('fact_x402_filtered_txns') }}
    WHERE fraud_flag = 0
)
, active_buyers AS (
    SELECT date, category_chain, COUNT(DISTINCT buyer_address) AS active_buyers
    FROM buyer_rows
    GROUP BY 1, 2
)
, cumulative_buyers_calc AS (
    SELECT
        date
        , category_chain
        , SUM(new_buyers) OVER (PARTITION BY category_chain ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_buyers
    FROM (
        SELECT date, category_chain, COUNT(*) AS new_buyers
        FROM (
            SELECT date, category_chain, buyer_address
                , ROW_NUMBER() OVER (PARTITION BY category_chain, buyer_address ORDER BY date) AS rn
            FROM buyer_rows
        )
        WHERE rn = 1
        GROUP BY date, category_chain
    )
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2025-05-01'
        and date_spine.date < to_date(sysdate())
)
, all_buckets as (
    -- Get all buckets with their first activity date
    select
        category_chain
        , MIN(date) as first_date
    from aggregated
    group by 1
)
, date_bucket_spine as (
    -- Create a row for every date × bucket combination (starting from each bucket's first activity)
    select
        date_spine.date
        , all_buckets.category_chain
    from date_spine
    cross join all_buckets
    where date_spine.date >= all_buckets.first_date
        and date_spine.date < to_date(sysdate())
)

select
    dbs.date
    , dbs.category_chain as bucket
    , COALESCE(aggregated.txns, 0) as txns
    , COALESCE(aggregated.volume, 0) as volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
    , COALESCE(aggregated.real_txns, 0) AS real_txns
    , COALESCE(aggregated.gamed_txns, 0) AS gamed_txns
    , COALESCE(aggregated.real_volume, 0) AS real_volume
    , COALESCE(aggregated.gamed_volume, 0) AS gamed_volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.gamed_txns, 0)::FLOAT / aggregated.txns::FLOAT ELSE 0 END AS percent_gamed_txns
    , CASE WHEN COALESCE(aggregated.volume, 0) > 0 THEN COALESCE(aggregated.gamed_volume, 0)::FLOAT / aggregated.volume::FLOAT ELSE 0 END AS percent_gamed_volume
    , COALESCE(active_sellers.active_sellers, 0) AS sellers
    , COALESCE(
        cumulative_sellers_calc.cumulative_sellers,
        LAG(cumulative_sellers_calc.cumulative_sellers) IGNORE NULLS OVER (PARTITION BY dbs.category_chain ORDER BY dbs.date),
        0
      ) AS cumulative_sellers
    , COALESCE(active_buyers.active_buyers, 0) AS buyers
    , COALESCE(
        cumulative_buyers_calc.cumulative_buyers,
        LAG(cumulative_buyers_calc.cumulative_buyers) IGNORE NULLS OVER (PARTITION BY dbs.category_chain ORDER BY dbs.date),
        0
      ) AS cumulative_buyers
from date_bucket_spine dbs
left join aggregated
    on dbs.date = aggregated.date
    and dbs.category_chain = aggregated.category_chain
left join active_sellers
    on dbs.date = active_sellers.date
    and dbs.category_chain = active_sellers.category_chain
left join cumulative_sellers_calc
    on dbs.date = cumulative_sellers_calc.date
    and dbs.category_chain = cumulative_sellers_calc.category_chain
left join active_buyers
    on dbs.date = active_buyers.date
    and dbs.category_chain = active_buyers.category_chain
left join cumulative_buyers_calc
    on dbs.date = cumulative_buyers_calc.date
    and dbs.category_chain = cumulative_buyers_calc.category_chain
