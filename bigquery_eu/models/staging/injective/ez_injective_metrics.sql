{{
    config(
        materialized="table",
    )
}}
-- Based on the `get_fundamental_data_for_chain` macro in the primary
-- repo
with
    min_date as (
        select min(raw_date) as start_date, from_address
        from {{ ref("fact_injective_transactions_silver_bigquery_v2") }}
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
            count(*) txns,
            sum(gas_usd) / count(*) as avg_txn_fee,
            count(distinct from_address) dau
        from {{ ref("fact_injective_transactions_silver_bigquery_v2") }}
        group by raw_date
    ),
    rolling_active_addresses as (
        select date, mau, wau from {{ ref("fact_injective_rolling_addresses") }}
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
    avg_txn_fee,
    COALESCE(dau - COALESCE(new_users.new_users, 0), 0) as returning_users,
    COALESCE(new_users.new_users, 0) as new_users,
    null as low_sleep_users,
    null as high_sleep_users,
    null as sybil_users,
    null as non_sybil_users
from chain_agg
left join new_users on chain_agg.date = new_users.start_date
left join rolling_active_addresses on chain_agg.date = rolling_active_addresses.date
where chain_agg.date < current_date()
