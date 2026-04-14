{{
    config(
        materialized="table",
        tags=["bitcoin-data"]
    )
}}
-- Based on the `get_fundamental_data_for_chain_by_category_v2` macro in the primary
-- repo
select 
        date,
        category,
        max(chain) as chain,
        sum(classic_txns) as classic_txns,
        sum(soroban_txns) as soroban_txns,
        sum(daily_fees) as daily_fees,
        sum(daily_resource_fees) as daily_resource_fees,
        sum(operations) as operations,
        sum(dau) as dau,
        sum(returning_users) as returning_users,
        sum(new_users) as new_users,
        sum(low_sleep_users) as low_sleep_users,
        sum(high_sleep_users) as high_sleep_users,
        sum(sybil_users) as sybil_users,
        sum(non_sybil_users) as non_sybil_users
    from {{ ref("ez_stellar_metrics_by_subcategory") }}
    group by category, date