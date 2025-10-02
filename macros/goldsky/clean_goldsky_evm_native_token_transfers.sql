{% macro clean_goldsky_evm_native_token_transfers(chain, native_token_coingecko_id='ethereum') %}

with
    prices as ({{ get_coingecko_price_with_latest(native_token_coingecko_id)}})
    , native_transfers as (
        --Native Transfers
        select
            block_timestamp
            , block_number
            , transaction_hash
            , transaction_index::number as transaction_index
            , row_number() over (partition by transaction_hash order by trace_address::string) as trace_index
            , from_address
            , to_address
            , value::float as value_raw
            , value::float / 1e18 as value_native
        from {{ref("fact_"~chain~"_traces")}}
        where status = 1
            and call_type not in ('delegatecall', 'staticcall')
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
        union all
        --Gas Fees you pay regardless of success
        select
            block_timestamp
            , block_number
            , transaction_hash
            , transaction_index::number as transaction_index
            , -1 as trace_index
            , from_address
            , '0x0000000000000000000000000000000000000000' as to_address
            , receipt_gas_used::float * gas_price::float as value_raw  
            , receipt_gas_used::float * gas_price::float / 1e18 as value_native
        from {{ref("fact_"~chain~"_transactions")}}
        {% if chain in ('celo') %}
            where fee_currency is null
        {% endif %}
        {% if is_incremental() %}
            {% if chain in ('celo') %} and {% else %} where {% endif %}
            block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
)

select 
    block_timestamp
    , block_number
    , transaction_hash
    , transaction_index
    , trace_index
    , chain_agnostic_id || ':' || 'native' as contract_address
    , from_address
    , to_address
    , value_raw::float as amount_raw
    , value_native::float as amount_native
    , case 
        -- No pricing for Ethereum Genesis transactions
        when '{{chain}}' = 'ethereum' and block_timestamp::date <= '2015-07-29' then value_native::float * coalesce(price, .31) 
        when '{{chain}}' = 'plasma' and block_timestamp::date <= '2025-09-24' then value_native::float * coalesce(price, .93) 
        else value_native::float * price
    end as amount
    , case 
        -- No pricing for Ethereum Genesis transactions
        when '{{chain}}' = 'ethereum' and block_timestamp::date <= '2015-07-29' then coalesce(price, .31) 
        when '{{chain}}' = 'plasma' and block_timestamp::date <= '2025-09-24' then coalesce(price, .93) 
        else price
    end as price
from native_transfers
left join prices 
    on native_transfers.block_timestamp::date = prices.date
left join {{ref("dim_chain_id_mapping")}} on chain_name = '{{chain}}'
where block_timestamp::date < to_date(sysdate())
    and value_raw > 0
{% endmacro %}

