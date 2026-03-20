{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="ez_mpp_metrics",
    materialized="incremental",
    unique_key=["date"],
    incremental_strategy="merge",
    on_schema_change="append_new_columns",
    merge_exclude_columns=["created_on"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="OUTPUT",
    schema="MPP",
    group="mpp",
    tags=["ez_metrics"]
) }}

{# ez_mpp_metrics: Daily aggregate MPP metrics (TOTAL dimension) #}
{# Reads entirely from gold_mpp_daily — no direct fact table scans #}

with date_spine as (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="to_date('2026-01-01')",
        end_date="to_date(sysdate())"
    ) }}
)

, date_spine_cleaned as (
    select date_day::date as date
    from date_spine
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
        , buyers
        , sellers
        , new_buyers
        , new_sellers
    from {{ ref('transform_mpp_daily') }}
)

-- Cumulative counts computed from transform_mpp_daily (small table, ~30 rows, no date filter needed).
-- daily_agg reads ALL of transform_mpp_daily so cumulative sums cover full history.
-- The build_date_cte_filter in the final SELECT only limits the MERGE window, not the cumulative input.
, cumulative as (
    select
        date
        , sum(new_buyers) over (order by date rows between unbounded preceding and current row) as cumulative_buyers
        , sum(new_sellers) over (order by date rows between unbounded preceding and current row) as cumulative_sellers
    from daily_agg
)

select
    ds.date

    -- Charge metrics
    , coalesce(d.charge_txns, 0) as charge_txns
    , coalesce(d.charge_volume, 0) as charge_volume
    -- Session metrics
    , coalesce(d.sessions_opened, 0) as sessions_opened
    , coalesce(d.settlements, 0) as settlements
    , coalesce(d.sessions_closed, 0) as sessions_closed
    , coalesce(d.session_volume, 0) as session_volume
    , coalesce(d.session_deposits, 0) as session_deposits
    -- Combined totals
    , coalesce(d.total_txns, 0) as txns
    , coalesce(d.total_volume, 0) as volume
    , case
        when coalesce(d.total_txns, 0) > 0
        then coalesce(d.total_volume, 0) / d.total_txns
        else 0
      end as avg_txn_size
    -- Participants
    , coalesce(d.buyers, 0) as buyers
    , coalesce(d.sellers, 0) as sellers
    , coalesce(
        cum.cumulative_buyers,
        lag(cum.cumulative_buyers) ignore nulls over (order by ds.date),
        0
      ) as cumulative_buyers
    , coalesce(
        cum.cumulative_sellers,
        lag(cum.cumulative_sellers) ignore nulls over (order by ds.date),
        0
      ) as cumulative_sellers

    -- Timestamps
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine_cleaned ds
left join daily_agg d on ds.date = d.date
left join cumulative cum on ds.date = cum.date
where ds.date < to_date(sysdate())
    and ds.date >= '2026-03-18'
    and {{ build_date_cte_filter(date_column='ds.date', lookback_days=lookback_days) }}
