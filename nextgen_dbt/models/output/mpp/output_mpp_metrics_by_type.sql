{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="ez_mpp_metrics_by_payment_type",
    materialized="incremental",
    unique_key=["date", "payment_type"],
    incremental_strategy="merge",
    on_schema_change="append_new_columns",
    merge_exclude_columns=["created_on"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="OUTPUT",
    schema="MPP",
    group="mpp",
    tags=["ez_metrics"]
) }}

{# Daily MPP metrics split by payment_type: 'Charge' or 'Session' #}
{# BREAKING: Table renamed from ez_mpp_metrics_by_type to ez_mpp_metrics_by_payment_type #}
{# Column renamed from 'type' to 'payment_type' to match DimensionTypes.PAYMENT_TYPE #}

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

-- Charge: one-time payments
, charge_daily as (
    select
        block_date as date
        , 'Charge' as payment_type
        , count(*) as txns
        , coalesce(sum(amount_usd), 0) as volume
        , count(distinct payer) as buyers
        , count(distinct recipient) as sellers
    from {{ ref('transform_mpp_txns') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1
)

-- Session: each on-chain settlement = 1 txn, volume = deltaPaid per settlement
, session_daily as (
    select
        block_date as date
        , 'Session' as payment_type
        , count(case when event_type = 'settled' then 1 end) as txns
        , coalesce(sum(settled_amount_usd), 0) as volume
        , count(distinct payer) as buyers
        , count(distinct payee) as sellers
    from {{ ref('transform_mpp_sessions') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1
)

-- Union charge + session
, combined as (
    select * from charge_daily
    union all
    select * from session_daily
)

-- Get all types with first activity date
, all_types as (
    select payment_type, min(date) as first_date
    from combined
    group by 1
)

-- Date x type spine
, date_type_spine as (
    select date_spine_cleaned.date, all_types.payment_type
    from date_spine_cleaned
    cross join all_types
    where date_spine_cleaned.date >= all_types.first_date
)

-- WARNING: Scans ALL history (no date filter) for first-appearance tracking. Required for correctness.
-- Cumulative buyers per type
, cumulative_buyers as (
    select
        date, payment_type
        , sum(new_buyers) over (partition by payment_type order by date rows between unbounded preceding and current row) as cumulative_buyers
    from (
        select date, payment_type, count(*) as new_buyers
        from (
            select date, payment_type, buyer, row_number() over (partition by payment_type, buyer order by date) as rn
            from (
                select block_date as date, 'Charge' as payment_type, payer as buyer from {{ ref('transform_mpp_txns') }}
                union all
                select block_date as date, 'Session' as payment_type, payer as buyer from {{ ref('transform_mpp_sessions') }}
            )
        )
        where rn = 1
        group by date, payment_type
    )
)

-- WARNING: Scans ALL history (no date filter) for first-appearance tracking. Required for correctness.
-- Cumulative sellers per type
, cumulative_sellers as (
    select
        date, payment_type
        , sum(new_sellers) over (partition by payment_type order by date rows between unbounded preceding and current row) as cumulative_sellers
    from (
        select date, payment_type, count(*) as new_sellers
        from (
            select date, payment_type, seller, row_number() over (partition by payment_type, seller order by date) as rn
            from (
                select block_date as date, 'Charge' as payment_type, recipient as seller from {{ ref('transform_mpp_txns') }}
                union all
                select block_date as date, 'Session' as payment_type, payee as seller from {{ ref('transform_mpp_sessions') }}
            )
        )
        where rn = 1
        group by date, payment_type
    )
)

select
    dts.date
    , dts.payment_type
    , coalesce(agg.txns, 0) as txns
    , coalesce(agg.volume, 0) as volume
    , case when coalesce(agg.txns, 0) > 0 then coalesce(agg.volume, 0) / agg.txns else 0 end as avg_txn_size
    , coalesce(agg.buyers, 0) as buyers
    , coalesce(agg.sellers, 0) as sellers
    , coalesce(
        ca.cumulative_buyers,
        lag(ca.cumulative_buyers) ignore nulls over (partition by dts.payment_type order by dts.date),
        0
      ) as cumulative_buyers
    , coalesce(
        cs.cumulative_sellers,
        lag(cs.cumulative_sellers) ignore nulls over (partition by dts.payment_type order by dts.date),
        0
      ) as cumulative_sellers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_type_spine dts
left join combined agg on dts.date = agg.date and dts.payment_type = agg.payment_type
left join cumulative_buyers ca on dts.date = ca.date and dts.payment_type = ca.payment_type
left join cumulative_sellers cs on dts.date = cs.date and dts.payment_type = cs.payment_type
where dts.date < to_date(sysdate())
    and dts.date >= '2026-03-18'
    and {{ build_date_cte_filter(date_column='dts.date', lookback_days=lookback_days) }}
