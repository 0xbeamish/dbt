{{
    config(
        materialized='incremental',
        unique_key=['date', 'type'],
        incremental_strategy='merge',
        snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
        on_schema_change='append_new_columns',
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{# ez_mpp_metrics_by_type: Daily MPP metrics split by payment type #}
{# type = 'Charge' (one-time TransferWithMemo payments) #}
{# type = 'Session' (streaming escrow-based payments) #}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2026-01-01'
        and date_spine.date < to_date(sysdate())
)

-- Charge: one-time payments
, charge_daily as (
    select
        block_date as date
        , 'Charge' as type
        , count(*) as txns
        , coalesce(sum(amount_usd), 0) as volume
        , count(distinct payer) as agents
        , count(distinct recipient) as servers
    from {{ ref('fact_mpp_txns') }}
    group by 1
)

-- Session: count settlements as payment txns (not opens/closes which are lifecycle events)
, session_daily as (
    select
        block_date as date
        , 'Session' as type
        , count(case when event_type = 'settled' then 1 end) as txns
        , coalesce(sum(settled_amount_usd), 0) as volume
        , count(distinct payer) as agents
        , count(distinct payee) as servers
    from {{ ref('fact_mpp_sessions') }}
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
    select type, min(date) as first_date
    from combined
    group by 1
)

-- Date x type spine
, date_type_spine as (
    select date_spine.date, all_types.type
    from date_spine
    cross join all_types
    where date_spine.date >= all_types.first_date
)

-- Cumulative agents per type
, cumulative_agents as (
    select
        date, type
        , sum(new_agents) over (partition by type order by date rows between unbounded preceding and current row) as cumulative_agents
    from (
        select date, type, count(*) as new_agents
        from (
            select date, type, agent, row_number() over (partition by type, agent order by date) as rn
            from (
                select block_date as date, 'Charge' as type, payer as agent from {{ ref('fact_mpp_txns') }}
                union all
                select block_date as date, 'Session' as type, payer as agent from {{ ref('fact_mpp_sessions') }}
            )
        )
        where rn = 1
        group by date, type
    )
)

-- Cumulative servers per type
, cumulative_servers as (
    select
        date, type
        , sum(new_servers) over (partition by type order by date rows between unbounded preceding and current row) as cumulative_servers
    from (
        select date, type, count(*) as new_servers
        from (
            select date, type, server, row_number() over (partition by type, server order by date) as rn
            from (
                select block_date as date, 'Charge' as type, recipient as server from {{ ref('fact_mpp_txns') }}
                union all
                select block_date as date, 'Session' as type, payee as server from {{ ref('fact_mpp_sessions') }}
            )
        )
        where rn = 1
        group by date, type
    )
)

select
    dts.date
    , dts.type
    , coalesce(agg.txns, 0) as txns
    , coalesce(agg.volume, 0) as volume
    , case when coalesce(agg.txns, 0) > 0 then coalesce(agg.volume, 0) / agg.txns else 0 end as avg_txn_size
    , coalesce(agg.agents, 0) as agents
    , coalesce(agg.servers, 0) as servers
    , coalesce(
        ca.cumulative_agents,
        lag(ca.cumulative_agents) ignore nulls over (partition by dts.type order by dts.date),
        0
      ) as cumulative_agents
    , coalesce(
        cs.cumulative_servers,
        lag(cs.cumulative_servers) ignore nulls over (partition by dts.type order by dts.date),
        0
      ) as cumulative_servers
    , sysdate() as created_on
    , sysdate() as modified_on
from date_type_spine dts
left join combined agg on dts.date = agg.date and dts.type = agg.type
left join cumulative_agents ca on dts.date = ca.date and dts.type = ca.type
left join cumulative_servers cs on dts.date = cs.date and dts.type = cs.type
where true
{{ ez_metrics_incremental('dts.date', backfill_date) }}
and dts.date < to_date(sysdate())
