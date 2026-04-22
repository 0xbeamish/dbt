{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_protocol',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
 }}

with aggregated as (
    select
        date
        , facilitator_name
        , COUNT(DISTINCT tx_hash) AS txns
        , SUM(amount_usd) AS volume
        , COUNT(DISTINCT CASE WHEN fraud_flag = 0 THEN tx_hash END) AS real_txns
        , COUNT(DISTINCT CASE WHEN fraud_flag = 1 THEN tx_hash END) AS gamed_txns
        , SUM(CASE WHEN fraud_flag = 0 THEN amount_usd ELSE 0 END) AS real_volume
        , SUM(CASE WHEN fraud_flag = 1 THEN amount_usd ELSE 0 END) AS gamed_volume
    from {{ ref('fact_x402_filtered_txns') }}
    group by date, facilitator_name
)
, qualified_sellers as (
    -- Base CTE for sellers meeting qualification criteria within each protocol:
    --   1. More than 2 real (non-gamed) transactions on that day
    --   2. At least 2 unique buyers (each with at least one real txn)
    select
        date
        , facilitator_name
        , ARRAY_TO_STRING(seller_address, ',') AS seller_key
    from {{ ref('fact_x402_filtered_txns') }}
    WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
        AND fraud_flag = 0  -- Only count real (non-gamed) transactions
    group by 1, 2, 3
    having COUNT(*) > 2  -- More than 2 real transactions
        AND COUNT(DISTINCT buyer_address) >= 2  -- At least 2 unique buyers
)
, active_sellers as (
    -- Count unique sellers active on each day within each protocol
    select
        date
        , facilitator_name
        , COUNT(DISTINCT seller_key) AS active_sellers
    from qualified_sellers
    group by 1, 2
)
, cumulative_sellers_calc as (
    -- Running total of unique sellers over time within each protocol
    select
        date
        , facilitator_name
        , SUM(new_sellers) OVER (PARTITION BY facilitator_name ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_sellers
    from (
        select
            date
            , facilitator_name
            , COUNT(*) AS new_sellers
        from (
            select
                date
                , facilitator_name
                , seller_key
                , ROW_NUMBER() OVER (PARTITION BY facilitator_name, seller_key ORDER BY date) AS rn
            from qualified_sellers
        )
        where rn = 1  -- First appearance of each seller within each protocol
        group by date, facilitator_name  -- Aggregate to one row per date + protocol
    )
)
, buyer_rows as (
    select date, facilitator_name, buyer_address
    from {{ ref('fact_x402_filtered_txns') }}
    where fraud_flag = 0
)
, active_buyers as (
    select date, facilitator_name, COUNT(DISTINCT buyer_address) AS active_buyers
    from buyer_rows
    group by 1, 2
)
, cumulative_buyers_calc as (
    select
        date
        , facilitator_name
        , SUM(new_buyers) OVER (PARTITION BY facilitator_name ORDER BY date ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cumulative_buyers
    from (
        select date, facilitator_name, COUNT(*) AS new_buyers
        from (
            select date, facilitator_name, buyer_address
                , ROW_NUMBER() OVER (PARTITION BY facilitator_name, buyer_address ORDER BY date) AS rn
            from buyer_rows
        )
        where rn = 1
        group by date, facilitator_name
    )
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2025-05-01'
        and date_spine.date < to_date(sysdate())
)
, all_protocols as (
    -- Get all protocols with their first activity date
    select
        facilitator_name
        , MIN(date) as first_date
    from aggregated
    group by 1
)
, date_protocol_spine as (
    -- Create a row for every date × protocol combination (starting from each protocol's first activity)
    select
        date_spine.date
        , all_protocols.facilitator_name
    from date_spine
    cross join all_protocols
    where date_spine.date >= all_protocols.first_date
        and date_spine.date < to_date(sysdate())
)

select
    dps.date
    , INITCAP(dps.facilitator_name) as protocol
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
        LAG(cumulative_sellers_calc.cumulative_sellers) IGNORE NULLS OVER (PARTITION BY dps.facilitator_name ORDER BY dps.date),
        0
      ) AS cumulative_sellers
    , COALESCE(active_buyers.active_buyers, 0) AS buyers
    , COALESCE(
        cumulative_buyers_calc.cumulative_buyers,
        LAG(cumulative_buyers_calc.cumulative_buyers) IGNORE NULLS OVER (PARTITION BY dps.facilitator_name ORDER BY dps.date),
        0
      ) AS cumulative_buyers
from date_protocol_spine dps
left join aggregated
    on dps.date = aggregated.date
    and dps.facilitator_name = aggregated.facilitator_name
left join active_sellers
    on dps.date = active_sellers.date
    and dps.facilitator_name = active_sellers.facilitator_name
left join cumulative_sellers_calc
    on dps.date = cumulative_sellers_calc.date
    and dps.facilitator_name = cumulative_sellers_calc.facilitator_name
left join active_buyers
    on dps.date = active_buyers.date
    and dps.facilitator_name = active_buyers.facilitator_name
left join cumulative_buyers_calc
    on dps.date = cumulative_buyers_calc.date
    and dps.facilitator_name = cumulative_buyers_calc.facilitator_name
