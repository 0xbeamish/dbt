{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_token',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

with aggregated as (
    select
        date
        , token_address
        , token_symbol
        , COUNT(DISTINCT tx_hash) AS txns
        , SUM(amount_usd) AS volume
        , COUNT(DISTINCT CASE WHEN fraud_flag = 0 THEN tx_hash END) AS real_txns
        , COUNT(DISTINCT CASE WHEN fraud_flag = 1 THEN tx_hash END) AS gamed_txns
        , SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume
        , SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END) AS gamed_volume
    from {{ ref('fact_x402_filtered_txns') }}
    where token_symbol IS NOT NULL
    group by date, token_address, token_symbol
)
, qualified_sellers AS (
    -- Base CTE for sellers meeting qualification criteria within each token:
    --   1. More than 2 real (non-gamed) transactions on that day
    --   2. At least 2 unique buyers (each with at least one real txn)
    SELECT
        date
        , token_address
        , ARRAY_TO_STRING(seller_address, ',') AS seller_key
    FROM {{ ref('fact_x402_filtered_txns') }}
    WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
        AND fraud_flag = 0  -- Only count real (non-gamed) transactions
        AND token_symbol IS NOT NULL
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
, cumulative_sellers_calc AS (
    -- Running total of unique sellers over time within each token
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
, buyer_rows AS (
    SELECT date, token_address, buyer_address
    FROM {{ ref('fact_x402_filtered_txns') }}
    WHERE fraud_flag = 0
        AND token_symbol IS NOT NULL
)
, active_buyers AS (
    SELECT date, token_address, COUNT(DISTINCT buyer_address) AS active_buyers
    FROM buyer_rows
    GROUP BY 1, 2
)
, cumulative_buyers_calc AS (
    SELECT
        date
        , token_address
        , SUM(new_buyers) OVER (PARTITION BY token_address ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_buyers
    FROM (
        SELECT date, token_address, COUNT(*) AS new_buyers
        FROM (
            SELECT date, token_address, buyer_address
                , ROW_NUMBER() OVER (PARTITION BY token_address, buyer_address ORDER BY date) AS rn
            FROM buyer_rows
        )
        WHERE rn = 1
        GROUP BY date, token_address
    )
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2025-05-01'
        and date_spine.date < to_date(sysdate())
)
, all_tokens as (
    -- Get all tokens with their first activity date and symbol
    select
        token_address
        , MAX(token_symbol) as token_symbol  -- Use MAX to get a consistent symbol
        , MIN(date) as first_date
    from aggregated
    group by 1
)
, date_token_spine as (
    -- Create a row for every date × token combination (starting from each token's first activity)
    select
        date_spine.date
        , all_tokens.token_address
        , all_tokens.token_symbol
    from date_spine
    cross join all_tokens
    where date_spine.date >= all_tokens.first_date
        and date_spine.date < to_date(sysdate())
)

select
    dts.date
    , dts.token_address as contract_address
    , dts.token_symbol as token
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
        LAG(cumulative_sellers_calc.cumulative_sellers) IGNORE NULLS OVER (PARTITION BY dts.token_address ORDER BY dts.date),
        0
      ) AS cumulative_sellers
    , COALESCE(active_buyers.active_buyers, 0) AS buyers
    , COALESCE(
        cumulative_buyers_calc.cumulative_buyers,
        LAG(cumulative_buyers_calc.cumulative_buyers) IGNORE NULLS OVER (PARTITION BY dts.token_address ORDER BY dts.date),
        0
      ) AS cumulative_buyers
from date_token_spine dts
left join aggregated
    on dts.date = aggregated.date
    and dts.token_address = aggregated.token_address
left join active_sellers
    on dts.date = active_sellers.date
    and dts.token_address = active_sellers.token_address
left join cumulative_sellers_calc
    on dts.date = cumulative_sellers_calc.date
    and dts.token_address = cumulative_sellers_calc.token_address
left join active_buyers
    on dts.date = active_buyers.date
    and dts.token_address = active_buyers.token_address
left join cumulative_buyers_calc
    on dts.date = cumulative_buyers_calc.date
    and dts.token_address = cumulative_buyers_calc.token_address
