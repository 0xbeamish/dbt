{{
    config(
        materialized="incremental",
        snowflake_warehouse="NEXTGEN_TEMPO_SMALL",
        unique_key=["date"],
        incremental_strategy="merge",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{# ez_mpp_metrics: Daily aggregate MPP metrics (TOTAL dimension) #}
{# Combines charge (TransferWithMemo) and session (escrow) activity #}
{# Tracks: txns, volume, agents (payers), servers (recipients), cumulative growth #}

{% set backfill_date = var("backfill_date", None) %}

with date_spine as (
    select date_spine.date
    from {{ ref('dim_date_spine') }} date_spine
    where date_spine.date >= '2026-01-01'
        and date_spine.date < to_date(sysdate())
)

-- Pre-aggregated charge + session metrics from fact_mpp_daily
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
    from {{ ref('fact_mpp_daily') }}
)

-- Combined unique agents (payers) per day across charges + sessions
, daily_agents as (
    select date, count(distinct agent) as agents
    from (
        select block_date as date, payer as agent from {{ ref('fact_mpp_txns') }}
        union all
        select block_date as date, payer as agent from {{ ref('fact_mpp_sessions') }}
    )
    group by 1
)

-- Combined unique servers (recipients/payees) per day
, daily_servers as (
    select date, count(distinct server) as servers
    from (
        select block_date as date, recipient as server from {{ ref('fact_mpp_txns') }}
        union all
        select block_date as date, payee as server from {{ ref('fact_mpp_sessions') }}
    )
    group by 1
)

-- Cumulative unique agents (first appearance tracking)
, cumulative_agents as (
    select
        date
        , sum(new_agents) over (order by date rows between unbounded preceding and current row) as cumulative_agents
    from (
        select date, count(*) as new_agents
        from (
            select date, agent, row_number() over (partition by agent order by date) as rn
            from (
                select block_date as date, payer as agent from {{ ref('fact_mpp_txns') }}
                union all
                select block_date as date, payer as agent from {{ ref('fact_mpp_sessions') }}
            )
        )
        where rn = 1
        group by date
    )
)

-- Cumulative unique servers
, cumulative_servers as (
    select
        date
        , sum(new_servers) over (order by date rows between unbounded preceding and current row) as cumulative_servers
    from (
        select date, count(*) as new_servers
        from (
            select date, server, row_number() over (partition by server order by date) as rn
            from (
                select block_date as date, recipient as server from {{ ref('fact_mpp_txns') }}
                union all
                select block_date as date, payee as server from {{ ref('fact_mpp_sessions') }}
            )
        )
        where rn = 1
        group by date
    )
)

select
    date_spine.date

    -- Charge metrics (from fact_mpp_daily)
    , coalesce(d.charge_txns, 0) as charge_txns
    , coalesce(d.charge_volume, 0) as charge_volume
    -- Session metrics (from fact_mpp_daily)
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
    , coalesce(da.agents, 0) as agents
    , coalesce(ds.servers, 0) as servers
    , coalesce(
        ca.cumulative_agents,
        lag(ca.cumulative_agents) ignore nulls over (order by date_spine.date),
        0
      ) as cumulative_agents
    , coalesce(
        cs.cumulative_servers,
        lag(cs.cumulative_servers) ignore nulls over (order by date_spine.date),
        0
      ) as cumulative_servers

    -- Timestamps
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join daily_agg d on date_spine.date = d.date
left join daily_agents da on date_spine.date = da.date
left join daily_servers ds on date_spine.date = ds.date
left join cumulative_agents ca on date_spine.date = ca.date
left join cumulative_servers cs on date_spine.date = cs.date
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
