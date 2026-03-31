{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_mpp_daily",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="merge",
    cluster_by=["block_date"],
    snowflake_warehouse='NEXTGEN_TEMPO_SMALL',
    database="TRANSFORM",
    schema="MPP",
    group="mpp"
) }}

{# Daily aggregation of all MPP activity: charges + sessions + fraud + participants #}
{# Downstream metrics models read from this table instead of scanning fact tables directly #}

with charge_daily as (
    select
        block_date,
        count(transaction_hash) as charge_txns,
        coalesce(sum(amount_usd), 0) as charge_volume_usd,
        count(case when fraud_flag = 0 then 1 end) as real_txns,
        count(case when fraud_flag = 1 then 1 end) as gamed_txns,
        coalesce(sum(case when fraud_flag = 0 then amount_usd end), 0) as real_volume_usd,
        coalesce(sum(case when fraud_flag = 1 then amount_usd end), 0) as gamed_volume_usd,
        count(case when is_split then 1 end) as split_charge_txns,
        coalesce(sum(case when is_split then amount_usd end), 0) as split_charge_volume_usd
    from {{ ref('transform_mpp_txns') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1
),

session_daily as (
    select
        block_date,
        count(case when event_type = 'channel_opened' then 1 end) as sessions_opened,
        count(case when event_type = 'settled' then 1 end) as settlements,
        count(case when event_type = 'channel_closed' then 1 end) as sessions_closed,
        coalesce(sum(case when event_type = 'settled' then settled_amount_usd end), 0) as session_volume_usd,
        coalesce(sum(case when event_type = 'channel_opened' then deposit_amount_usd end), 0) as session_deposits_usd,
        -- Session fraud breakdown (settlements only — that's where value moves)
        count(case when event_type = 'settled' and fraud_flag = 0 then 1 end) as session_real_txns,
        count(case when event_type = 'settled' and fraud_flag = 1 then 1 end) as session_gamed_txns,
        coalesce(sum(case when event_type = 'settled' and fraud_flag = 0 then settled_amount_usd end), 0) as session_real_volume_usd,
        coalesce(sum(case when event_type = 'settled' and fraud_flag = 1 then settled_amount_usd end), 0) as session_gamed_volume_usd
    from {{ ref('transform_mpp_sessions') }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    group by 1
),

-- Daily unique buyers (payers) across charges + sessions
daily_buyers as (
    select date, count(distinct buyer) as buyers
    from (
        select block_date as date, payer as buyer from {{ ref('transform_mpp_txns') }}
        where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
        union all
        select block_date as date, payer as buyer from {{ ref('transform_mpp_sessions') }}
        where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    )
    group by 1
),

-- Daily unique sellers (recipients/payees) across charges + sessions
daily_sellers as (
    select date, count(distinct seller) as sellers
    from (
        select t.block_date as date, f.value::varchar as seller
        from {{ ref('transform_mpp_txns') }} t,
            lateral flatten(input => t.all_recipients) f
        where {{ build_date_cte_filter(date_column='t.block_date', lookback_days=lookback_days) }}
        union all
        select block_date as date, payee as seller from {{ ref('transform_mpp_sessions') }}
        where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    )
    group by 1
),

-- New buyers appearing for the first time on each day.
-- WARNING: Scans ALL history on every run (no date filter) for first-appearance detection.
-- Fine at current scale (~24K rows) but will degrade unbounded. Optimize when volume grows.
new_buyers_daily as (
    select date, count(*) as new_buyers
    from (
        select date, buyer, row_number() over (partition by buyer order by date) as rn
        from (
            select block_date as date, payer as buyer from {{ ref('transform_mpp_txns') }}
            union all
            select block_date as date, payer as buyer from {{ ref('transform_mpp_sessions') }}
        )
    )
    where rn = 1
    group by date
),

-- New sellers appearing for the first time on each day (same full-history scan caveat as new_buyers)
new_sellers_daily as (
    select date, count(*) as new_sellers
    from (
        select date, seller, row_number() over (partition by seller order by date) as rn
        from (
            select t.block_date as date, f.value::varchar as seller
            from {{ ref('transform_mpp_txns') }} t,
                lateral flatten(input => t.all_recipients) f
            union all
            select block_date as date, payee as seller from {{ ref('transform_mpp_sessions') }}
        )
    )
    where rn = 1
    group by date
),

{# Qualified participant metrics (consistent with x402 — see mpp-methodology.md) #}
{{ mpp_qualified_participants(dimension_columns=[], include_buyers=true, filter_fraud_flag=true) }},

combined as (
    select
        coalesce(c.block_date, s.block_date) as block_date,
        coalesce(c.charge_txns, 0) as charge_txns,
        coalesce(c.charge_volume_usd, 0) as charge_volume_usd,
        coalesce(c.real_txns, 0) as real_txns,
        coalesce(c.gamed_txns, 0) as gamed_txns,
        coalesce(c.real_volume_usd, 0) as real_volume_usd,
        coalesce(c.gamed_volume_usd, 0) as gamed_volume_usd,
        coalesce(s.sessions_opened, 0) as sessions_opened,
        coalesce(s.settlements, 0) as settlements,
        coalesce(s.sessions_closed, 0) as sessions_closed,
        coalesce(s.session_volume_usd, 0) as session_volume_usd,
        coalesce(s.session_deposits_usd, 0) as session_deposits_usd,
        coalesce(s.session_real_txns, 0) as session_real_txns,
        coalesce(s.session_gamed_txns, 0) as session_gamed_txns,
        coalesce(s.session_real_volume_usd, 0) as session_real_volume_usd,
        coalesce(s.session_gamed_volume_usd, 0) as session_gamed_volume_usd,
        coalesce(c.split_charge_txns, 0) as split_charge_txns,
        coalesce(c.split_charge_volume_usd, 0) as split_charge_volume_usd
    from charge_daily c
    full outer join session_daily s on c.block_date = s.block_date
)

select
    block_date,
    'tempo' as chain,
    charge_txns,
    charge_volume_usd,
    real_txns,
    gamed_txns,
    real_volume_usd,
    gamed_volume_usd,
    -- BREAKING CHANGE: percent_gamed_txns/volume was renamed to percent_gamed_charge_txns/volume.
    -- The new percent_gamed_txns/volume (below) now uses combined charges+sessions.
    -- Direct SQL consumers of FACT_MPP_DAILY should update references accordingly.
    case when charge_txns > 0 then gamed_txns::float / charge_txns else 0 end as percent_gamed_charge_txns,
    case when charge_volume_usd > 0 then gamed_volume_usd / charge_volume_usd else 0 end as percent_gamed_charge_volume,
    -- Split metrics include both real and gamed transactions (pre-fraud-filter).
    -- At current scale (~45 splits), a fraud breakdown is not warranted.
    split_charge_txns,
    split_charge_volume_usd,
    sessions_opened,
    settlements,
    sessions_closed,
    session_volume_usd,
    session_deposits_usd,
    -- Session fraud breakdown
    session_real_txns,
    session_gamed_txns,
    session_real_volume_usd,
    session_gamed_volume_usd,
    -- Payment count: charges + settlements (each on-chain settlement = 1 session txn)
    charge_txns + settlements as total_txns,
    charge_volume_usd + session_volume_usd as total_volume_usd,
    -- Combined real/gamed across charges + sessions
    real_txns + session_real_txns as total_real_txns,
    gamed_txns + session_gamed_txns as total_gamed_txns,
    real_volume_usd + session_real_volume_usd as total_real_volume_usd,
    gamed_volume_usd + session_gamed_volume_usd as total_gamed_volume_usd,
    -- Combined fraud percentages (charges + sessions)
    case when (charge_txns + settlements) > 0
        then (gamed_txns + session_gamed_txns)::float / (charge_txns + settlements)
        else 0
    end as percent_gamed_txns,
    case when (charge_volume_usd + session_volume_usd) > 0
        then (gamed_volume_usd + session_gamed_volume_usd) / (charge_volume_usd + session_volume_usd)
        else 0
    end as percent_gamed_volume,
    -- Participants (unqualified — all addresses, including gamed)
    coalesce(db.buyers, 0) as buyers,
    coalesce(dse.sellers, 0) as sellers,
    coalesce(nb.new_buyers, 0) as new_buyers,
    coalesce(ns.new_sellers, 0) as new_sellers,
    -- Qualified participants (fraud_flag=0; sellers: >2 txns + ≥2 unique buyers; buyers: ≥1 real txn)
    coalesce(qs.qualified_sellers, 0) as qualified_sellers,
    coalesce(qb.qualified_buyers, 0) as qualified_buyers,
    coalesce(nqs.new_qualified_sellers, 0) as new_qualified_sellers,
    coalesce(nqb.new_qualified_buyers, 0) as new_qualified_buyers
from combined
left join daily_buyers db on combined.block_date = db.date
left join daily_sellers dse on combined.block_date = dse.date
left join new_buyers_daily nb on combined.block_date = nb.date
left join new_sellers_daily ns on combined.block_date = ns.date
left join mpp_daily_qualified_sellers qs on combined.block_date = qs.date
left join mpp_daily_qualified_buyers qb on combined.block_date = qb.date
left join mpp_new_qualified_sellers nqs on combined.block_date = nqs.date
left join mpp_new_qualified_buyers nqb on combined.block_date = nqb.date
