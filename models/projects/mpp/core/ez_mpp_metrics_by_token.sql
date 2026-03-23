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
        , token_address as token
        , count(*) as charge_txns
        , coalesce(sum(amount_usd), 0) as charge_volume
        , count(case when fraud_flag = 0 then 1 end) as real_txns
        , count(case when fraud_flag = 1 then 1 end) as gamed_txns
        , coalesce(sum(case when fraud_flag = 0 then amount_usd end), 0) as real_volume
        , coalesce(sum(case when fraud_flag = 1 then amount_usd end), 0) as gamed_volume
        , count(distinct payer) as buyers
        , count(distinct recipient) as sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
    where token_address is not null
    {% if is_incremental() %}
        and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1, 2
)

, session_daily as (
    select
        block_date as date
        , token_address as token
        , count(case when event_type = 'settled' then 1 end) as session_txns
        , coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as session_volume
        , count(case when event_type = 'settled' and fraud_flag = 0 then 1 end) as session_real_txns
        , count(case when event_type = 'settled' and fraud_flag = 1 then 1 end) as session_gamed_txns
        , coalesce(sum(case when event_type = 'settled' and fraud_flag = 0 then settled_amount_usd end), 0) as session_real_volume
        , coalesce(sum(case when event_type = 'settled' and fraud_flag = 1 then settled_amount_usd end), 0) as session_gamed_volume
        , count(distinct payer) as session_buyers
        , count(distinct payee) as session_sellers
    from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
    where token_address is not null
    {% if is_incremental() %}
        and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1, 2
)

, combined as (
    select
        coalesce(c.date, s.date) as date
        , coalesce(c.token, s.token) as token
        , coalesce(c.charge_txns, 0) + coalesce(s.session_txns, 0) as txns
        , coalesce(c.charge_volume, 0) + coalesce(s.session_volume, 0) as volume
        , coalesce(c.real_txns, 0) + coalesce(s.session_real_txns, 0) as real_txns
        , coalesce(c.gamed_txns, 0) + coalesce(s.session_gamed_txns, 0) as gamed_txns
        , coalesce(c.real_volume, 0) + coalesce(s.session_real_volume, 0) as real_volume
        , coalesce(c.gamed_volume, 0) + coalesce(s.session_gamed_volume, 0) as gamed_volume
        , coalesce(c.charge_txns, 0) as charge_txns
        , coalesce(c.charge_volume, 0) as charge_volume
        , coalesce(s.session_txns, 0) as session_txns
        , coalesce(s.session_volume, 0) as session_volume
    from charge_daily c
    full outer join session_daily s
        on c.date = s.date and c.token = s.token
)

, all_tokens as (
    select token, min(date) as first_date
    from combined
    group by 1
)

, date_token_spine as (
    select date_spine.date, all_tokens.token
    from date_spine
    cross join all_tokens
    where date_spine.date >= all_tokens.first_date
)

, daily_buyers as (
    select date, token, count(distinct buyer) as buyers
    from (
        select block_date as date, token_address as token, payer as buyer from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
        where token_address is not null
        {% if is_incremental() %}
            and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        union all
        select block_date as date, token_address as token, payer as buyer from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
        where token_address is not null
        {% if is_incremental() %}
            and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
    )
    group by 1, 2
)

, daily_sellers as (
    select date, token, count(distinct seller) as sellers
    from (
        select block_date as date, token_address as token, recipient as seller from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
        where token_address is not null
        {% if is_incremental() %}
            and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
        union all
        select block_date as date, token_address as token, payee as seller from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
        where token_address is not null
        {% if is_incremental() %}
            and block_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
    )
    group by 1, 2
)

, cumulative_buyers as (
    select
        date, token
        , sum(new_buyers) over (partition by token order by date rows between unbounded preceding and current row) as cumulative_buyers
    from (
        select date, token, count(*) as new_buyers
        from (
            select date, token, buyer, row_number() over (partition by token, buyer order by date) as rn
            from (
                select block_date as date, token_address as token, payer as buyer from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
                where token_address is not null
                union all
                select block_date as date, token_address as token, payer as buyer from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
                where token_address is not null
            )
        )
        where rn = 1
        group by date, token
    )
)

, cumulative_sellers as (
    select
        date, token
        , sum(new_sellers) over (partition by token order by date rows between unbounded preceding and current row) as cumulative_sellers
    from (
        select date, token, count(*) as new_sellers
        from (
            select date, token, seller, row_number() over (partition by token, seller order by date) as rn
            from (
                select block_date as date, token_address as token, recipient as seller from {{ source('TRANSFORM_MPP', 'FACT_MPP_TXNS') }}
                where token_address is not null
                union all
                select block_date as date, token_address as token, payee as seller from {{ source('TRANSFORM_MPP', 'FACT_MPP_SESSIONS') }}
                where token_address is not null
            )
        )
        where rn = 1
        group by date, token
    )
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
    , coalesce(db.buyers, 0) as buyers
    , coalesce(dse.sellers, 0) as sellers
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
left join combined agg on dts.date = agg.date and dts.token = agg.token
left join daily_buyers db on dts.date = db.date and dts.token = db.token
left join daily_sellers dse on dts.date = dse.date and dts.token = dse.token
left join cumulative_buyers cb on dts.date = cb.date and dts.token = cb.token
left join cumulative_sellers cs on dts.date = cs.date and dts.token = cs.token
where true
{{ ez_metrics_incremental('dts.date', backfill_date) }}
and dts.date < to_date(sysdate())
