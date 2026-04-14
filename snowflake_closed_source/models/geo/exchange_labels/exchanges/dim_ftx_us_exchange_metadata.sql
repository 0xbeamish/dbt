{{ config(materialized="table", snowflake_warehouse="EXCHANGE_LABELS") }}

select distinct
    address,
    chains.chain,
    'ftx_us' as exchange_id,
    case
        when name = 'ftx.us hot_wallet'
        then 'false'
        when name = 'ftx.us deposit_wallet'
        then 'true'
    end as deposit_wallet,
    case
        when name = 'ftx.us hot_wallet'
        then 'true'
        when name = 'ftx.us deposit_wallet'
        then 'false'
    end as withdraw_wallet,
    'united_states' as country
from pc_dbt_db.prod.dim_contracts_gold tags
left join {{ ref("dim_evm_chains") }} chains
where
    lower(app) in ('ftx.us')
    and tags.chain in (select chain from {{ ref("dim_evm_chains") }})

union all

select distinct
    address,
    chain,
    'ftx_us' as exchange_id,
    case
        when name = 'ftx.us hot_wallet'
        then 'false'
        when name = 'ftx.us deposit_wallet'
        then 'true'
    end as deposit_wallet,
    case
        when name = 'ftx.us hot_wallet'
        then 'true'
        when name = 'ftx.us deposit_wallet'
        then 'false'
    end as withdraw_wallet,
    'united_states' as country
from pc_dbt_db.prod.dim_contracts_gold tags
where
    lower(app) in ('ftx.us')
    and chain not in (select chain from {{ ref("dim_evm_chains") }})
