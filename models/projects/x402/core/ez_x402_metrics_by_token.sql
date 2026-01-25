{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_token',
        tags=["ez_metrics"],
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
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
where aggregated.token_address is not null
    and date_spine.date < to_date(sysdate())
    and {{ filter_null_metrics(['aggregated']) }}

