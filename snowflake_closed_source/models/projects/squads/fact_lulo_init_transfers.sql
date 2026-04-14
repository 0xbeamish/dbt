{{config(materialized="incremental",  unique_key=['transaction_hash', 'event_index', 'contract_address'], snowflake_warehouse="SQUADS")}}

select distinct s.block_timestamp, transaction_hash, event_index, contract_address, to_address, from_address, amount_native
from pc_dbt_db.prod.fact_solana_token_transfers s
inner join {{ref("fact_lulo_init_transactions")}} on tx_id = transaction_hash
where contract_address in ('EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v', 'DGuwEKWqapDjicWinSk8GaPx35pn5vvXAjXyd8rAwE4u')
    and to_address <> '1nc1nerator11111111111111111111111111111111'
    {% if is_incremental() %}
        and s.block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}
