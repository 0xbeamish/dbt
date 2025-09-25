{% macro clean_goldsky_erc20_transfers(chain) %}
with 
data as (
    select
        parquet_raw:address::string as contract_address
        , parquet_raw:amount::double as amount_raw
        , parquet_raw:block_hash::string as block_hash
        , parquet_raw:block_number::integer as block_number
        , parquet_raw:block_timestamp::timestamp_ntz as block_timestamp
        , parquet_raw:id::string as id
        , parquet_raw:log_index::integer as event_index
        , parquet_raw:recipient::string as to_address
        , parquet_raw:sender::string as from_address
        , parquet_raw:transaction_hash::string as transaction_hash
        , parquet_raw:transaction_index::integer as transaction_index
        from {{ source("PROD_LANDING", "raw_" ~ chain  ~ "_erc20_transfers_parquet") }}
        {% if is_incremental() %}
            where parquet_raw:block_timestamp::timestamp_ntz >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
)
, prices as (
    {{ get_multiple_coingecko_price_with_latest(chain) }}
)
select
    data.block_timestamp
    , data.block_number
    , data.transaction_hash
    , data.transaction_index
    , data.event_index
    , data.contract_address
    , lower(data.from_address) as from_address
    , lower(data.to_address) as to_address
    , data.amount_raw / pow(10, prices.decimals) as amount_native
    , amount_native * prices.price as amount
    , prices.price
from data
left join prices
    on data.block_timestamp::date = prices.date
    and lower(data.contract_address) = lower(prices.contract_address)
qualify row_number() over (partition by transaction_hash, event_index order by block_timestamp desc) = 1
{% endmacro %}