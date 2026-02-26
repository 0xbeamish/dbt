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
, sellers as (
    select
        date
        , fraud_flag
        , COUNT(DISTINCT seller_key) AS sellers
    from (
        select
            date
            , fraud_flag
            , ARRAY_TO_STRING(seller_address, ',') AS seller_key
        from {{ ref('fact_x402_all_txns') }}
        WHERE facilitator_name != 'other'  -- Exclude unlabeled facilitators
        group by 1, 2, 3
        having COUNT(DISTINCT buyer_address) >= 2
    )
    group by 1, 2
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
    , COALESCE(sellers.sellers, 0) AS sellers
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
left join sellers
    on date_spine.date = sellers.date
    and aggregated.fraud_flag = sellers.fraud_flag
where aggregated.fraud_flag is not null
    and date_spine.date < to_date(sysdate())
order by date desc, version asc

