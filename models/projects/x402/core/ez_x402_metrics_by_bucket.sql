{{
    config(
        materialized='table',
        snowflake_warehouse='X402',
        database='X402',
        schema='core',
        alias='ez_metrics_by_bucket',
        tags=["ez_metrics"],
    )
 }}

with aggregated as (
    select
        date
        , category || ' (' || INITCAP(chain) || ')' as category_chain
        , COUNT(DISTINCT tx_hash) as txns
        , SUM(amount_usd) as volume
    from {{ ref('fact_x402_all_txns') }}
    group by 1, 2
)
, date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date between '2025-05-01' and to_date(sysdate())
)

select
    date_spine.date
    , aggregated.category_chain as bucket
    , aggregated.txns
    , aggregated.volume
    , CASE WHEN COALESCE(aggregated.txns, 0) > 0 THEN COALESCE(aggregated.volume, 0) / aggregated.txns ELSE 0 END AS avg_txn_size
from date_spine
left join aggregated
    on date_spine.date = aggregated.date
where aggregated.category_chain is not null
    and date_spine.date < to_date(sysdate())
