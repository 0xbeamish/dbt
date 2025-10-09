{{config(materialized="incremental", snowflake_warehouse="STANDARD_8D737A18", unique_key=["transaction_hash", "transfer_index"])}}

 select
    ca.chain_agnostic_id as chain_id
    , 'hyperevm' as chain_name
    , case 
        when st.contract_address = 'eip155:999:native' then 'eip155:999:native'
        when substr(ca.chain_agnostic_id, 0, 7) = 'eip155:' then lower(ca.chain_agnostic_id || ':' || replace(replace(st.contract_address, '0x', ''), '0:', '')) 
        else ca.chain_agnostic_id || ':' || replace(replace(st.contract_address, '0x', ''), '0:', '') 
    end as asset_id
    , st.contract_address
    , ctm.symbol AS asset_symbol
    , transaction_hash
    , block_timestamp as transaction_timestamp
    , transaction_index as transaction_position
    , case
        when event_index = -1 and trace_index = -1 then -1
        else row_number() over (
            partition by transaction_hash 
            order by 
                case 
                    when event_index = -1 and trace_index = -1 then 2 -- gas transfers last (excluded anyway)
                    when event_index != -1 then 0                     -- events first
                    else 1                                            -- traces second
                end,
                coalesce(nullif(event_index, -1), 0),                 -- order events by event_index
                coalesce(nullif(trace_index, -1), 0)                  -- order traces by trace_index
        ) - 1
    end as transfer_index
    , block_timestamp::date as date_day
    , block_number

    , from_address as sender_address
    , to_address as receiver_address
    
    , amount_raw as amount_asset_raw
    , amount_native as amount_asset
    , amount as amount_asset_usd
    , price
    
from {{ ref('fact_hyperevm_transfers') }} st
left join {{ ref("chain_agnostic_ids") }} ca
    on 'hyperevm' = ca.chain
left join {{ ref('dim_coingecko_token_map')}} ctm
    on lower(st.contract_address) = lower(ctm.contract_address)
    and ctm.chain = 'hyperevm'
{% if is_incremental() %} 
    where block_timestamp >= (
        select dateadd('day', -3, max(transaction_timestamp))
        from {{ this }}
    )
{% endif %}
