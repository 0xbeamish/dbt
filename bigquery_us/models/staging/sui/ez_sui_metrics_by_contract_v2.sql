{{
    config(
        materialized="table",
        tags=["bitcoin-data"]
    )
}}
-- Based on the `get_fundamental_data_for_chain_by_contractn` macro in the primary
-- repo
with
    contract_data as (
        select
            package as contract_address,
            raw_date as date,
            max(name) name,
            max(chain) as chain,
            max(app) as app,
            max(friendly_name) as friendly_name,
            ROUND(sum(tx_fee), 3) gas,
            sum(gas_usd) gas_usd,
            count(*) txns,
            count(distinct from_address) dau,
            max(category) category
        from {{ ref("fact_sui_transactions_silver_bigquery_v2") }}
        group by date, contract_address
    )
select
    contract_data.date,
    contract_data.contract_address,
    chain,
    name,
    app,
    friendly_name,
    category,
    gas,
    gas_usd,
    txns,
    dau
from contract_data
where contract_data.date < current_date()
