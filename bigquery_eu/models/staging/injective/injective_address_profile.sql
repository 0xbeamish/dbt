{{ config(materialized="table") }}
-- Calculate stats for addresses based on our transactions table
select
    from_address,
    count(distinct contract_address) as pairs_traded,
    count(*) as transactions,
    sum(coalesce(safe_cast(gas_usd as float64), 0)) as gas_spend_usd
from {{ ref("fact_injective_transactions_silver_bigquery_v2") }}
where friendly_name like 'Helix'
group by 1
order by 3 desc
