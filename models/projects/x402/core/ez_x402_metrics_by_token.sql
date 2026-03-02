{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_token',
        tags=["ez_metrics", "ai_agent_enabled"],
    )
 }}

with aggregated as (
    select
        date
        , token_address
        , token_symbol
        , SUM(txns) as txns
        , SUM(volume) as volume
        , SUM(real_txns) AS real_txns
        , SUM(gamed_txns) AS gamed_txns
        , SUM(real_volume) AS real_volume
        , SUM(gamed_volume) AS gamed_volume
    from {{ ref('fact_x402_agg_txns') }}
    group by 1, 2, 3
)
, qualified_sellers AS (
    -- Base CTE for sellers meeting qualification criteria within each token:
    --   1. More than 2 real (non-gamed) transactions on that day
    --   2. At least 2 unique buyers (each with at least one real txn)
    SELECT
        date
        , token_address
        , ARRAY_TO_STRING(seller_address, ',') AS seller_key
    FROM {{ ref('fact_x402_all_txns') }}
    WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
        AND fraud_flag = 0  -- Only count real (non-gamed) transactions
    GROUP BY 1, 2, 3
    HAVING COUNT(*) > 2  -- More than 2 real transactions
        AND COUNT(DISTINCT buyer_address) >= 2  -- At least 2 unique buyers
)
, active_sellers AS (
    -- Count unique sellers active on each day within each token
    SELECT
        date
        , token_address
        , COUNT(DISTINCT seller_key) AS active_sellers
    FROM qualified_sellers
    GROUP BY 1, 2
)
, cumulative_sellers AS (
    -- Running total of unique sellers over time within each token (one row per date + token)
    SELECT
        date
        , token_address
        , SUM(new_sellers) OVER (PARTITION BY token_address ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_sellers
    FROM (
        SELECT
            date
            , token_address
            , COUNT(*) AS new_sellers
        FROM (
            SELECT
                date
                , token_address
                , seller_key
                , ROW_NUMBER() OVER (PARTITION BY token_address, seller_key ORDER BY date) AS rn
            FROM qualified_sellers
        )
        WHERE rn = 1  -- First appearance of each seller within each token
        GROUP BY date, token_address  -- Aggregate to one row per date + token
    )
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2025-05-01' and to_date(sysdate())
)

select
    date_spine.date
    , aggregated.token_address as contract_address
    , aggregated.token_symbol as token
    , aggregated.txns
    , aggregated.volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
    , COALESCE(aggregated.real_txns, 0) AS real_txns
    , COALESCE(aggregated.gamed_txns, 0) AS gamed_txns
    , COALESCE(aggregated.real_volume, 0) AS real_volume
    , COALESCE(aggregated.gamed_volume, 0) AS gamed_volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.gamed_txns, 0)::FLOAT / aggregated.txns::FLOAT ELSE 0 END AS percent_gamed_txns
    , CASE WHEN COALESCE(aggregated.volume, 0) > 0 THEN COALESCE(aggregated.gamed_volume, 0)::FLOAT / aggregated.volume::FLOAT ELSE 0 END AS percent_gamed_volume
    , COALESCE(active_sellers.active_sellers, 0) AS sellers  -- Unique sellers active on a given day (>2 real txns, >=2 unique buyers)
    , COALESCE(cumulative_sellers.cumulative_sellers, LAG(cumulative_sellers.cumulative_sellers) IGNORE NULLS OVER (PARTITION BY COALESCE(cumulative_sellers.token_address, aggregated.token_address) ORDER BY date_spine.date)) AS cumulative_sellers
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
left join active_sellers
    on date_spine.date = active_sellers.date
    and aggregated.token_address = active_sellers.token_address
left join cumulative_sellers
    on date_spine.date = cumulative_sellers.date
    and aggregated.token_address = cumulative_sellers.token_address
where aggregated.token_address is not null
    and date_spine.date < to_date(sysdate())
    and {{ filter_null_metrics(['aggregated']) }}
