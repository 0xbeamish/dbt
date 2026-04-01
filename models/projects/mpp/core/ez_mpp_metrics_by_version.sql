{# Dependency: FACT_MPP_DAILY_BY_VERSION must be built first (from nextgen_dbt transform_mpp_daily_by_version). #}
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
        group="ez_metrics",
        tags=["ez_metrics", "production"],
    )
}}

{# Combined charges + sessions by fraud flag (Real vs Gamed) #}
{# Buyers excluded — buyer definition requires fraud_flag=0, making the split meaningless #}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2026-03-18'
        and date_spine.date < to_date(sysdate())
)

, daily_agg as (
    select
        block_date as date
        , fraud_flag
        , txns
        , volume_usd as volume
        , qualified_sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY_BY_VERSION') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)

, all_versions as (
    select fraud_flag, min(date) as first_date
    from daily_agg
    group by 1
)

, date_version_spine as (
    select date_spine.date, all_versions.fraud_flag
    from date_spine
    cross join all_versions
    where date_spine.date >= all_versions.first_date
)

{# Cumulative needs full history — reads from source directly #}
, cumulative_sellers as (
    select block_date as date, fraud_flag
        , sum(new_qualified_sellers) over (partition by fraud_flag order by block_date rows between unbounded preceding and current row) as cumulative_sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY_BY_VERSION') }}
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
    , coalesce(agg.qualified_sellers, 0) as sellers
    , coalesce(
        cs.cumulative_sellers,
        lag(cs.cumulative_sellers) ignore nulls over (partition by dvs.fraud_flag order by dvs.date),
        0
      ) as cumulative_sellers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_version_spine dvs
left join daily_agg agg on dvs.date = agg.date and dvs.fraud_flag = agg.fraud_flag
left join cumulative_sellers cs on dvs.date = cs.date and dvs.fraud_flag = cs.fraud_flag
where true
{{ ez_metrics_incremental('dvs.date', backfill_date) }}
and dvs.date < to_date(sysdate())
