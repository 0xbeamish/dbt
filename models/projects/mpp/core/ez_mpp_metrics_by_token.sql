{# Dependency: FACT_MPP_DAILY_BY_TOKEN must be built first (from nextgen_dbt transform_mpp_daily_by_token). #}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEXTGEN_TEMPO_SMALL",
        database="RESULTS",
        schema="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date", "token"],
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
        , token_address as token
        , total_txns as txns
        , total_volume_usd as volume
        , total_real_txns as real_txns
        , total_gamed_txns as gamed_txns
        , total_real_volume_usd as real_volume
        , total_gamed_volume_usd as gamed_volume
        , charge_txns
        , charge_volume_usd as charge_volume
        , session_txns
        , session_volume_usd as session_volume
        , qualified_sellers
        , qualified_buyers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY_BY_TOKEN') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)

, all_tokens as (
    select token, min(date) as first_date
    from daily_agg
    group by 1
)

, date_token_spine as (
    select date_spine.date, all_tokens.token
    from date_spine
    cross join all_tokens
    where date_spine.date >= all_tokens.first_date
)

{# Cumulative needs full history — reads from source directly #}
, cumulative_sellers as (
    select block_date as date, token_address as token
        , sum(new_qualified_sellers) over (partition by token_address order by block_date rows between unbounded preceding and current row) as cumulative_sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY_BY_TOKEN') }}
)
, cumulative_buyers as (
    select block_date as date, token_address as token
        , sum(new_qualified_buyers) over (partition by token_address order by block_date rows between unbounded preceding and current row) as cumulative_buyers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_DAILY_BY_TOKEN') }}
)

select
    dts.date
    , dts.token
    , coalesce(agg.txns, 0) as txns
    , coalesce(agg.volume, 0) as volume
    , case when coalesce(agg.txns, 0) > 0 then coalesce(agg.volume, 0) / agg.txns else 0 end as avg_txn_size
    , coalesce(agg.real_txns, 0) as real_txns
    , coalesce(agg.gamed_txns, 0) as gamed_txns
    , coalesce(agg.real_volume, 0) as real_volume
    , coalesce(agg.gamed_volume, 0) as gamed_volume
    , case
        when coalesce(agg.txns, 0) > 0
        then coalesce(agg.gamed_txns, 0) / agg.txns
        else 0
      end as percent_gamed_txns
    , case
        when coalesce(agg.volume, 0) > 0
        then coalesce(agg.gamed_volume, 0) / agg.volume
        else 0
      end as percent_gamed_volume
    , coalesce(agg.charge_txns, 0) as charge_txns
    , coalesce(agg.charge_volume, 0) as charge_volume
    , coalesce(agg.session_txns, 0) as session_txns
    , coalesce(agg.session_volume, 0) as session_volume
    , coalesce(agg.qualified_buyers, 0) as buyers
    , coalesce(agg.qualified_sellers, 0) as sellers
    , coalesce(
        cb.cumulative_buyers,
        lag(cb.cumulative_buyers) ignore nulls over (partition by dts.token order by dts.date),
        0
      ) as cumulative_buyers
    , coalesce(
        cs.cumulative_sellers,
        lag(cs.cumulative_sellers) ignore nulls over (partition by dts.token order by dts.date),
        0
      ) as cumulative_sellers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_token_spine dts
left join daily_agg agg on dts.date = agg.date and dts.token = agg.token
left join cumulative_buyers cb on dts.date = cb.date and dts.token = cb.token
left join cumulative_sellers cs on dts.date = cs.date and dts.token = cs.token
where true
{{ ez_metrics_incremental('dts.date', backfill_date) }}
and dts.date < to_date(sysdate())
