{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEXTGEN_TEMPO_SMALL",
        database="RESULTS",
        schema="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date", "version"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{# Combined charges + sessions by fraud flag (Real vs Gamed) #}
{# Buyers excluded — fraud analysis is seller-focused #}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2026-03-18'
        and date_spine.date < to_date(sysdate())
)

, charge_agg as (
    select
        block_date as date
        , fraud_flag
        , count(*) as txns
        , coalesce(sum(amount_usd), 0) as volume
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1, 2
)

, session_agg as (
    select
        block_date as date
        , fraud_flag
        , count(case when event_type = 'settled' then 1 end) as txns
        , coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as volume
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1, 2
)

, aggregated as (
    select
        coalesce(c.date, s.date) as date
        , coalesce(c.fraud_flag, s.fraud_flag) as fraud_flag
        , coalesce(c.txns, 0) + coalesce(s.txns, 0) as txns
        , coalesce(c.volume, 0) + coalesce(s.volume, 0) as volume
    from charge_agg c
    full outer join session_agg s
        on c.date = s.date and c.fraud_flag = s.fraud_flag
)

, daily_sellers as (
    select date, fraud_flag, count(distinct seller) as sellers
    from (
        select block_date as date, fraud_flag, recipient as seller
        from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
        where recipient is not null
        {% if is_incremental() %}
            and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        union all
        select block_date as date, fraud_flag, payee as seller
        from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
        where payee is not null
        {% if is_incremental() %}
            and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
    )
    group by 1, 2
)

{# cumulative_sellers needs full history for first-appearance detection — no incremental filter #}
, cumulative_sellers as (
    select
        date, fraud_flag
        , sum(new_sellers) over (partition by fraud_flag order by date rows between unbounded preceding and current row) as cumulative_sellers
    from (
        select date, fraud_flag, count(*) as new_sellers
        from (
            select date, fraud_flag, seller
                , row_number() over (partition by fraud_flag, seller order by date) as rn
            from (
                select block_date as date, fraud_flag, recipient as seller
                from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
                where recipient is not null
                union all
                select block_date as date, fraud_flag, payee as seller
                from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
                where payee is not null
            )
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
    , coalesce(ds.sellers, 0) as sellers
    , coalesce(
        csv.cumulative_sellers,
        lag(csv.cumulative_sellers) ignore nulls over (partition by dvs.fraud_flag order by dvs.date),
        0
      ) as cumulative_sellers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_version_spine dvs
left join aggregated agg on dvs.date = agg.date and dvs.fraud_flag = agg.fraud_flag
left join daily_sellers ds on dvs.date = ds.date and dvs.fraud_flag = ds.fraud_flag
left join cumulative_sellers csv on dvs.date = csv.date and dvs.fraud_flag = csv.fraud_flag
where true
{{ ez_metrics_incremental('dvs.date', backfill_date) }}
and dvs.date < to_date(sysdate())
