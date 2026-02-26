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
, sellers AS (
    SELECT
        date
        , token_address
        , COUNT(DISTINCT seller_key) AS sellers
    FROM (
        SELECT
            date
            , token_address
            , ARRAY_TO_STRING(seller_address, ',') AS seller_key
        FROM {{ ref('fact_x402_all_txns') }}
        WHERE facilitator_name != 'other'
        GROUP BY 1, 2, 3
        HAVING COUNT(DISTINCT buyer_address) >= 2
    )
    GROUP BY 1, 2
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
    , COALESCE(sellers.sellers, 0) AS sellers
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
left join sellers
    on date_spine.date = sellers.date
    and aggregated.token_address = sellers.token_address
where aggregated.token_address is not null
    and date_spine.date < to_date(sysdate())
    and {{ filter_null_metrics(['aggregated']) }}

