{{ config(materialized="table", snowflake_warehouse="EXCHANGE_LABELS") }}

with
    evm_addresses as (
        select distinct
            address,
            chains.chain,
            'binance_us' as exchange_id,
            'true' as deposit_wallet,
            'true' as withdraw_wallet,
            'united_states' as country
        from pc_dbt_db.prod.dim_contracts_gold tags
        left join {{ ref("dim_evm_chains") }} chains
        where
            lower(app) in ('binance_us')
            and tags.chain in (select chain from {{ ref("dim_evm_chains") }})
    ),
    non_evm_addresses as (
        select distinct
            address,
            chain,
            'binance_us' as exchange_id,
            'true' as deposit_wallet,
            'true' as withdraw_wallet,
            'united_states' as country
        from pc_dbt_db.prod.dim_contracts_gold tags
        where
            lower(app) in ('binance_us')
            and tags.chain not in (select chain from {{ ref("dim_evm_chains") }})
    )
select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
from evm_addresses

union all

select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
from non_evm_addresses
