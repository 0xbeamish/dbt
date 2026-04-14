{{config(materialized="incremental",  unique_key=['transaction_hash', 'event_index'], snowflake_warehouse="SQUADS")}}

select *
from pc_dbt_db.prod.fact_solana_token_transfers
where contract_address = 'DZDmictk59W6FywCTSWM1hYubawbaMJnCch74oiQYrJQ'
{% if is_incremental() %}
    and block_timestamp > (select max(block_timestamp) from {{ this }})
{% endif %}
qualify row_number() over (partition by transaction_hash, event_index order by block_timestamp desc) = 1
