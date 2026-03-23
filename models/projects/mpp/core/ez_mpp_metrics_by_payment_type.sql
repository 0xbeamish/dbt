{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEXTGEN_TEMPO_SMALL",
        database="RESULTS",
        schema="ez_metrics",
        incremental_strategy="merge",
        unique_key=["date", "payment_type"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2026-03-18'
        and date_spine.date < to_date(sysdate())
)

, charge_daily as (
    select
        block_date as date
        , 'Charge' as payment_type
        , count(*) as txns
        , coalesce(sum(amount_usd), 0) as volume
        , count(case when fraud_flag = 0 then 1 end) as real_txns
        , count(case when fraud_flag = 1 then 1 end) as gamed_txns
        , coalesce(sum(case when fraud_flag = 0 then amount_usd end), 0) as real_volume
        , coalesce(sum(case when fraud_flag = 1 then amount_usd end), 0) as gamed_volume
        , count(distinct payer) as buyers
        , count(distinct recipient) as sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1
)

, session_daily as (
    select
        block_date as date
        , 'Session' as payment_type
        , count(case when event_type = 'settled' then 1 end) as txns
        , coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as volume
        , count(case when event_type = 'settled' and fraud_flag = 0 then 1 end) as real_txns
        , count(case when event_type = 'settled' and fraud_flag = 1 then 1 end) as gamed_txns
        , coalesce(sum(case when event_type = 'settled' and fraud_flag = 0 then settled_amount_usd end), 0) as real_volume
        , coalesce(sum(case when event_type = 'settled' and fraud_flag = 1 then settled_amount_usd end), 0) as gamed_volume
        , count(distinct payer) as buyers
        , count(distinct payee) as sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
    {% if is_incremental() %}
        where block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1
)

, combined as (
    select * from charge_daily
    union all
    select * from session_daily
)

, all_types as (
    select payment_type, min(date) as first_date
    from combined
    group by 1
)

, date_type_spine as (
    select date_spine.date, all_types.payment_type
    from date_spine
    cross join all_types
    where date_spine.date >= all_types.first_date
)

, cumulative_buyers as (
    select
        date, payment_type
        , sum(new_buyers) over (partition by payment_type order by date rows between unbounded preceding and current row) as cumulative_buyers
    from (
        select date, payment_type, count(*) as new_buyers
        from (
            select date, payment_type, buyer, row_number() over (partition by payment_type, buyer order by date) as rn
            from (
                select block_date as date, 'Charge' as payment_type, payer as buyer from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
                union all
                select block_date as date, 'Session' as payment_type, payer as buyer from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
            )
        )
        where rn = 1
        group by date, payment_type
    )
)

, cumulative_sellers as (
    select
        date, payment_type
        , sum(new_sellers) over (partition by payment_type order by date rows between unbounded preceding and current row) as cumulative_sellers
    from (
        select date, payment_type, count(*) as new_sellers
        from (
            select date, payment_type, seller, row_number() over (partition by payment_type, seller order by date) as rn
            from (
                select block_date as date, 'Charge' as payment_type, recipient as seller from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
                union all
                select block_date as date, 'Session' as payment_type, payee as seller from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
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
where true
{{ ez_metrics_incremental('dts.date', backfill_date) }}
and dts.date < to_date(sysdate())
