{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="ez_mpp_metrics_by_token",
    materialized="incremental",
    unique_key=["date", "token"],
    incremental_strategy="merge",
    on_schema_change="append_new_columns",
    merge_exclude_columns=["created_on"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="OUTPUT",
    schema="MPP",
    group="mpp",
    tags=["ez_metrics"]
) }}

{# ez_mpp_metrics_by_token: Daily MPP metrics split by TIP-20 token address #}
{# Combines charge and session activity per token #}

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

-- Charge metrics per token per day
, charge_daily as (
    select
        block_date as date
        , token_address as token
        , count(*) as charge_txns
        , coalesce(sum(amount_usd), 0) as charge_volume
        , count(distinct payer) as buyers
        , count(distinct recipient) as sellers
    from {{ ref('transform_mpp_txns') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
)

-- Session metrics per token per day (token propagated from ChannelOpened via channel_id)
, session_daily as (
    select
        block_date as date
        , token_address as token
        , count(case when event_type = 'settled' then 1 end) as session_txns
        , coalesce(sum(settled_amount_usd), 0) as session_volume
        , count(distinct payer) as session_buyers
        , count(distinct payee) as session_sellers
    from {{ ref('transform_mpp_sessions') }}
    where token_address is not null
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1, 2
)

-- Combine charge + session per token per day
, combined as (
    select
        coalesce(c.date, s.date) as date
        , coalesce(c.token, s.token) as token
        , coalesce(c.charge_txns, 0) + coalesce(s.session_txns, 0) as txns
        , coalesce(c.charge_volume, 0) + coalesce(s.session_volume, 0) as volume
        , coalesce(c.charge_txns, 0) as charge_txns
        , coalesce(c.charge_volume, 0) as charge_volume
        , coalesce(s.session_txns, 0) as session_txns
        , coalesce(s.session_volume, 0) as session_volume
    from charge_daily c
    full outer join session_daily s
        on c.date = s.date and c.token = s.token
)

-- All tokens with first activity date.
-- Note: on incremental runs, tokens with no activity in the lookback window will be absent
-- from the spine and won't receive zero-filled rows. This is acceptable — dormant tokens
-- retain their last values in the target table via the MERGE strategy.
, all_tokens as (
    select token, min(date) as first_date
    from combined
    group by 1
)

-- Date x token spine
, date_token_spine as (
    select date_spine_cleaned.date, all_tokens.token
    from date_spine_cleaned
    cross join all_tokens
    where date_spine_cleaned.date >= all_tokens.first_date
)

-- Unique buyers per token (across charges + sessions)
, daily_buyers as (
    select date, token, count(distinct buyer) as buyers
    from (
        select block_date as date, token_address as token, payer as buyer from {{ ref('transform_mpp_txns') }}
        where token_address is not null
            and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        union all
        select block_date as date, token_address as token, payer as buyer from {{ ref('transform_mpp_sessions') }}
        where token_address is not null
            and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    )
    group by 1, 2
)

-- Unique sellers per token
, daily_sellers as (
    select date, token, count(distinct seller) as sellers
    from (
        select block_date as date, token_address as token, recipient as seller from {{ ref('transform_mpp_txns') }}
        where token_address is not null
            and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        union all
        select block_date as date, token_address as token, payee as seller from {{ ref('transform_mpp_sessions') }}
        where token_address is not null
            and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    )
    group by 1, 2
)

-- WARNING: Scans ALL history (no date filter) for first-appearance tracking. Required for correctness.
-- Cumulative unique buyers per token
, cumulative_buyers as (
    select
        date, token
        , sum(new_buyers) over (partition by token order by date rows between unbounded preceding and current row) as cumulative_buyers
    from (
        select date, token, count(*) as new_buyers
        from (
            select date, token, buyer, row_number() over (partition by token, buyer order by date) as rn
            from (
                select block_date as date, token_address as token, payer as buyer from {{ ref('transform_mpp_txns') }}
                where token_address is not null
                union all
                select block_date as date, token_address as token, payer as buyer from {{ ref('transform_mpp_sessions') }}
                where token_address is not null
            )
        )
        where rn = 1
        group by date, token
    )
)

-- WARNING: Scans ALL history (no date filter) for first-appearance tracking. Required for correctness.
-- Cumulative unique sellers per token
, cumulative_sellers as (
    select
        date, token
        , sum(new_sellers) over (partition by token order by date rows between unbounded preceding and current row) as cumulative_sellers
    from (
        select date, token, count(*) as new_sellers
        from (
            select date, token, seller, row_number() over (partition by token, seller order by date) as rn
            from (
                select block_date as date, token_address as token, recipient as seller from {{ ref('transform_mpp_txns') }}
                where token_address is not null
                union all
                select block_date as date, token_address as token, payee as seller from {{ ref('transform_mpp_sessions') }}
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
where dts.date < to_date(sysdate())
    and dts.date >= '2026-03-18'
    and {{ build_date_cte_filter(date_column='dts.date', lookback_days=lookback_days) }}
