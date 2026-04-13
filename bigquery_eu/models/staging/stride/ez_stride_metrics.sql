{{ config(materialized="table", tags=["stride"]) }}

with
    min_date as (
        select min(raw_date) as start_date, from_address
        from {{ ref("fact_stride_transactions_silver_bigquery") }}
        group by from_address
    ),

    new_users as (
        select count(distinct from_address) as new_users, start_date
        from min_date
        group by start_date
    ),

    chain_agg as (
        select
            raw_date as date,
            max(chain) as chain,
            sum(tx_fee) as fees_native,
            sum(gas_usd) as fees_usd,
            count(*) as txns,
            sum(gas_usd) / count(*) as avg_txn_fee,
            count(distinct from_address) as dau
        from {{ ref("fact_stride_transactions_silver_bigquery") }}
        group by raw_date
    ),

    rolling_active_addresses as (
        select date, mau, wau from {{ ref("fact_stride_rolling_addresses") }}
    ),

    financial_metrics as (
        select
            date,
            total_staking_yield_usd,
            total_supply_side_revenue_usd,
            protocol_revenue_usd,
            operating_expenses_usd,
            protocol_earnings_usd
        from {{ ref("ez_stride_fees_revs_expenses") }}
    ),
    tvl as (select date, tvl, tvl_net_change from {{ ref("fact_stride_tvl") }})

select
    chain_agg.date,
    chain,
    txns,
    dau,
    wau,
    mau,
    fees_native,
    fees_usd,
    coalesce(tvl.tvl, 0) as tvl,
    coalesce(tvl.tvl_net_change, 0) as tvl_net_change,
    avg_txn_fee,
    (dau - new_users.new_users) as returning_users,
    new_users.new_users,
    null as low_sleep_users,
    null as high_sleep_users,
    null as sybil_users,
    null as non_sybil_users,
    fm.total_staking_yield_usd,
    fm.total_supply_side_revenue_usd,
    fm.protocol_revenue_usd,
    fm.operating_expenses_usd,
    fm.protocol_earnings_usd
from chain_agg
left join new_users on chain_agg.date = new_users.start_date
left join rolling_active_addresses on chain_agg.date = rolling_active_addresses.date
left join financial_metrics fm on chain_agg.date = fm.date
left join tvl on chain_agg.date = tvl.date
where chain_agg.date < current_date()
