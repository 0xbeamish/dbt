{# Dependency: FACT_MPP_DAILY must be built first (from nextgen_dbt transform_mpp_daily). #}
{# Run order: nextgen transforms → legacy ez_metrics. See mpp-methodology.md §7 for full refresh instructions. #}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEXTGEN_TEMPO_SMALL",
        database="RESULTS",
        schema="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "production"],
    )
}}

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
        , charge_txns
        , charge_volume_usd as charge_volume
        , sessions_opened
        , settlements
        , sessions_closed
        , session_volume_usd as session_volume
        , session_deposits_usd as session_deposits
        , total_txns
        , total_volume_usd as total_volume
        , total_real_txns as real_txns
        , total_gamed_txns as gamed_txns
        , total_real_volume_usd as real_volume
        , total_gamed_volume_usd as gamed_volume
        , qualified_sellers
        , qualified_buyers
        , new_qualified_sellers
        , new_qualified_buyers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)

{# Cumulative needs full history — reads from source directly, not the incrementally-filtered daily_agg #}
, cumulative_sellers as (
    select block_date as date
        , sum(new_qualified_sellers) over (order by block_date rows between unbounded preceding and current row) as cumulative_sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY') }}
)
, cumulative_buyers as (
    select block_date as date
        , sum(new_qualified_buyers) over (order by block_date rows between unbounded preceding and current row) as cumulative_buyers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY') }}
)

select
    date_spine.date

    , coalesce(d.charge_txns, 0) as charge_txns
    , coalesce(d.charge_volume, 0) as charge_volume
    , coalesce(d.sessions_opened, 0) as sessions_opened
    , coalesce(d.settlements, 0) as settlements
    , coalesce(d.sessions_closed, 0) as sessions_closed
    , coalesce(d.session_volume, 0) as session_volume
    , coalesce(d.session_deposits, 0) as session_deposits
    , coalesce(d.total_txns, 0) as txns
    , coalesce(d.total_volume, 0) as volume
    , case
        when coalesce(d.total_txns, 0) > 0
        then coalesce(d.total_volume, 0) / d.total_txns
        else 0
      end as avg_txn_size
    , coalesce(d.real_txns, 0) as real_txns
    , coalesce(d.gamed_txns, 0) as gamed_txns
    , coalesce(d.real_volume, 0) as real_volume
    , coalesce(d.gamed_volume, 0) as gamed_volume
    , case
        when coalesce(d.total_txns, 0) > 0
        then coalesce(d.gamed_txns, 0) / d.total_txns
        else 0
      end as percent_gamed_txns
    , case
        when coalesce(d.total_volume, 0) > 0
        then coalesce(d.gamed_volume, 0) / d.total_volume
        else 0
      end as percent_gamed_volume
    , coalesce(d.qualified_buyers, 0) as buyers
    , coalesce(d.qualified_sellers, 0) as sellers
    , coalesce(
        cb.cumulative_buyers,
        lag(cb.cumulative_buyers) ignore nulls over (order by date_spine.date),
        0
      ) as cumulative_buyers
    , coalesce(
        cs.cumulative_sellers,
        lag(cs.cumulative_sellers) ignore nulls over (order by date_spine.date),
        0
      ) as cumulative_sellers

    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join daily_agg d on date_spine.date = d.date
left join cumulative_buyers cb on date_spine.date = cb.date
left join cumulative_sellers cs on date_spine.date = cs.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
