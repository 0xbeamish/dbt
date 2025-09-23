-- THis macro use
{% macro forward_filled_balances_for_contract(chain, contract_address) %}

with
    token_metadata as (
        select
            contract_address
            , decimals
        from {{ ref("dim_coingecko_token_map") }}
        where chain = '{{ chain }}'
            and lower(contract_address) = lower('{{ contract_address }}')
    )
    , address_balances as (
        select
            ab.address
            , ab.contract_address
            , block_timestamp
            , balance_raw
            , balance_raw / pow(10, decimals) as balance_native
        from {{ ref("fact_" ~ chain ~ "_address_balances") }} ab
        left join token_metadata
            on lower(ab.contract_address) = lower(token_metadata.contract_address)
        where block_timestamp < to_date(sysdate()) and lower(ab.contract_address) = lower('{{ contract_address }}')
        {% if is_incremental() %}
            and block_timestamp > (select dateadd('day', -3, max(date)) from {{ this }}) 
        {% endif %}
    )
    {% if is_incremental() %}
        --Get the most recent data in the existing table
        , stale_balances as (
            select 
                date as block_timestamp
                , t.contract_address
                , t.address
                , t.balance_raw
                , t.balance_native
            from {{ this }} t
            where date = (select dateadd('day', -3, max(date)) from {{ this }})
        )
    {% endif %}
    , heal_balance_table as (
        -- address_balances and stale_address_balances do not over lap
        -- address_balances select every row greater than the most recent date in the table
        -- stale_address_balances selects the most recent date in the table
        select
            block_timestamp
            , contract_address
            , address
            , balance_raw
            , balance_native
        from address_balances
        {% if is_incremental() %}
            union
            select 
                block_timestamp
                , contract_address
                , address
                , balance_raw
                , balance_native
            from stale_balances
        {% endif %}
    ) 
    , balances as (
        select 
            block_timestamp::date as date
            , contract_address
            , address
            , balance_raw
            , balance_native
        from (
            select 
                block_timestamp
                , contract_address
                , address
                , balance_raw
                , balance_native
                , row_number() over (partition by block_timestamp::date, contract_address, address order by block_timestamp desc) AS rn
            from heal_balance_table
        )
        where rn = 1
    )
    , date_range as (
        select 
            min(block_timestamp)::date as date
            , contract_address
            , address
        from heal_balance_table
        group by contract_address, address
        
        union all   
        
        select
            dateadd(day, 1, date) as date
            , contract_address
            , address
        from date_range
        where date < dateadd(day, -1, to_date(sysdate()))
    )
    , historical_supply_by_address_balances as (
        select
            date
            , address
            , contract_address
            , coalesce(
                balance_raw, 
                LAST_VALUE(balances.balance_raw ignore nulls) over (
                    partition by contract_address, address
                    order by date
                    rows between unbounded preceding and current row
                ) 
            )  as balance_raw
            , coalesce(
                balance_native, 
                LAST_VALUE(balances.balance_native ignore nulls) over (
                    partition by contract_address, address
                    order by date
                    rows between unbounded preceding and current row
                ) 
            )  as balance_native
        from date_range
        left join balances using (date, contract_address, address)
    )
    , prices as ({{ get_multiple_coingecko_price_with_latest(chain) }} )
    , address_balances_with_prices as (
        select
            date
            , contract_address
            , address
            , price
            , balance_raw
            , balance_native
            , balance_native * price as balance
            , '{{ chain }}' as chain
            , date || '-' || address || '-' || contract_address as unique_id
        from historical_supply_by_address_balances
        left join prices using (date, contract_address)
    )
select 
    date
    , contract_address
    , address
    , balance_raw
    , balance_native
    , price
    , balance
    , chain
    , unique_id
from address_balances_with_prices
{% endmacro %}