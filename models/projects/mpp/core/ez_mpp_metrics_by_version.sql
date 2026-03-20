{{
    config(
        materialized='incremental',
        unique_key=['date', 'version'],
        incremental_strategy='merge',
        snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{# ez_mpp_metrics_by_version: Daily MPP charge metrics split by Real vs Gamed #}
{# version = 'Real' (fraud_flag = 0) or 'Gamed' (fraud_flag = 1) #}
{# Only applies to charges — sessions don't have fraud detection yet #}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2026-01-01'
        and date_spine.date < to_date(sysdate())
)

, aggregated as (
    select
        block_date as date
        , fraud_flag
        , count(*) as txns
        , coalesce(sum(amount_usd), 0) as volume
    from {{ ref('fact_mpp_txns') }}
    group by 1, 2
)

, qualified_servers as (
    select
        block_date as date
        , fraud_flag
        , recipient as server_key
    from {{ ref('fact_mpp_txns') }}
    where recipient is not null
    group by 1, 2, 3
    having count(*) > 2
        and count(distinct payer) >= 2
)

, active_servers as (
    select date, fraud_flag, count(distinct server_key) as active_servers
    from qualified_servers
    group by 1, 2
)

, cumulative_servers as (
    select
        date, fraud_flag
        , sum(new_servers) over (partition by fraud_flag order by date rows between unbounded preceding and current row) as cumulative_servers
    from (
        select date, fraud_flag, count(*) as new_servers
        from (
            select date, fraud_flag, server_key
                , row_number() over (partition by fraud_flag, server_key order by date) as rn
            from qualified_servers
        )
        where rn = 1
        group by date, fraud_flag
    )
)

, all_versions as (
    select fraud_flag, min(date) as first_date
    from aggregated
    group by 1
)

, date_version_spine as (
    select date_spine.date, all_versions.fraud_flag
    from date_spine
    cross join all_versions
    where date_spine.date >= all_versions.first_date
)

select
    dvs.date
    , case
        when dvs.fraud_flag = 1 then 'Gamed'
        when dvs.fraud_flag = 0 then 'Real'
        else 'Unknown'
      end as version
    , coalesce(agg.txns, 0) as txns
    , coalesce(agg.volume, 0) as volume
    , case when coalesce(agg.txns, 0) > 0 then coalesce(agg.volume, 0) / agg.txns else 0 end as avg_txn_size
    , coalesce(asv.active_servers, 0) as servers
    , coalesce(
        csv.cumulative_servers,
        lag(csv.cumulative_servers) ignore nulls over (partition by dvs.fraud_flag order by dvs.date),
        0
      ) as cumulative_servers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_version_spine dvs
left join aggregated agg on dvs.date = agg.date and dvs.fraud_flag = agg.fraud_flag
left join active_servers asv on dvs.date = asv.date and dvs.fraud_flag = asv.fraud_flag
left join cumulative_servers csv on dvs.date = csv.date and dvs.fraud_flag = csv.fraud_flag
where true
{{ ez_metrics_incremental('dvs.date', backfill_date) }}
and dvs.date < to_date(sysdate())
