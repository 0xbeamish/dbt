{{ config(materialized="table", snowflake_warehouse="EXCHANGE_LABELS") }}

with
    evm_addresses as (
        select distinct
            address,
            chains.chain,
            'coinone' as exchange_id,
            case
                when name = 'coinone 1'
                then 'false'
                when name = 'coinone deposit_wallet'
                then 'true'
            end as deposit_wallet,
            case
                when name = 'coinone 1'
                then 'true'
                when name = 'coinone deposit_wallet'
                then 'false'
            end as withdraw_wallet,
            'south_korea' as country
        from pc_dbt_db.prod.dim_contracts_gold tags
        left join {{ ref("dim_evm_chains") }} chains
        where
            lower(name) in ('coinone deposit_wallet', 'coinone 1')
            and tags.chain in (select chain from {{ ref("dim_evm_chains") }})
    ),
    non_evm_addresses as (
        select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
        from
            (
                values
                    (
                        'TDoyjmPJHzRFmYfCRLRsPhKjLETwd9fKr9',
                        'tron',
                        'coinone',
                        'false',
                        'true',
                        'türkiye'
                    )
            ) as t(
                address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
            )
    )

select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
from evm_addresses
union all
select address, chain, exchange_id, deposit_wallet, withdraw_wallet, country
from non_evm_addresses
