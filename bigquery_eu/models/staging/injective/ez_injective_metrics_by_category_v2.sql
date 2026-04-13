{{
    config(
        materialized="table",
    )
}}
-- Based on the `get_fundamental_data_for_chain_by_category_v2` macro in the primary
-- repo
select 
        date,
        category,
        max(chain) as chain,
        sum(gas) as gas,
        sum(gas_usd) as gas_usd,
        sum(txns) as txns,
        sum(dau) as dau,
        sum(returning_users) as returning_users,
        sum(new_users) as new_users,
        sum(low_sleep_users) as low_sleep_users,
        sum(high_sleep_users) as high_sleep_users,
        sum(sybil_users) as sybil_users,
        sum(non_sybil_users) as non_sybil_users
    from {{ ref("ez_injective_metrics_by_subcategory") }}
    group by category, date