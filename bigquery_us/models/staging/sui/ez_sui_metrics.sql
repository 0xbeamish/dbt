{{
    config(
        materialized="table",
        tags=["bitcoin-data"]
    )
}}
-- Based on the `get_fundamental_data_for_chain` macro in the primary
-- repo
with
    min_date as (
        select min(raw_date) as start_date, from_address
        from {{ ref("fact_sui_transactions_silver_bigquery_v2") }}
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
            sum(tx_fee) fees_native,
            sum(gas_usd) fees,
            sum(native_revenue) as revenue_native,
            sum(revenue) as revenue,
            count(*) txns,
            sum(gas_usd) / count(*) as avg_txn_fee,
            count(distinct from_address) dau
        from {{ ref("fact_sui_transactions_silver_bigquery_v2") }}
        group by raw_date
    ),
    rolling_active_addresses as (
        select date, mau, wau
        from {{ ref("fact_sui_rolling_active_addresses_bigquery") }}
    )
    , epoch_staking_data as (
        select
            date,
            stake_subsidy_amount as mints_native
        from {{ ref('fact_sui_epoch_data') }}
    )
select
    chain_agg.date,
    chain,
    txns,
    dau,
    wau,
    mau,
    fees_native,
    fees,
    revenue_native,
    revenue,
    avg_txn_fee,
    (dau - new_users.new_users) as returning_users,
    new_users.new_users,
    epoch_staking_data.mints_native
from chain_agg
left join new_users on chain_agg.date = new_users.start_date
left join rolling_active_addresses on chain_agg.date = rolling_active_addresses.date
left join epoch_staking_data on chain_agg.date = epoch_staking_data.date
where chain_agg.date < current_date()
qualify row_number() over (partition by date order by mints_native desc) = 1