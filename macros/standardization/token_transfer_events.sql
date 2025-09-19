{% macro token_transfer_events(chain, realtime=False) %}
with 
    prices as ({{get_multiple_coingecko_price_with_latest(chain)}})
    , contract_addresses as (
        select 
            distinct 
            contract_address,
            symbol,
            decimals
        from prices
    ), token_transfers as (
        select
            block_timestamp,
            block_number,
            transaction_hash,
            transaction_index,
            event_index,
            contract_address,
            decoded_log:"from"::string as from_address,
            decoded_log:"to"::string as to_address,
            try_to_number(decoded_log:"value"::string) as amount_raw
        from {{ ref("fact_" ~ chain ~ "_decoded_events") }}
        where topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
            and data != '0x'
            and amount_raw is not null
        {% if is_incremental() and realtime %}
            and block_timestamp >= (select dateadd('day', -1, max(block_timestamp)) from {{ this }})
        {% elif is_incremental() and not realtime %}
            and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    )
select 
    block_timestamp
    , block_number
    , transaction_hash
    , transaction_index
    , event_index
    , token_transfers.contract_address
    , lower(from_address) as from_address
    , lower(to_address) as to_address
    , amount_raw
    , amount_raw / pow(10, contract_addresses.decimals) as amount_native
    , amount_native * prices.price as amount
    , prices.price
from token_transfers
left join prices
    on token_transfers.block_timestamp::date = prices.date
    and lower(token_transfers.contract_address) = lower(prices.contract_address)
left join contract_addresses 
    on lower(token_transfers.contract_address) = lower(contract_addresses.contract_address)
{% endmacro %}
