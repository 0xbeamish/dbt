-- Currently only supports solana
{% macro token_balance_forward_filled(chain, token_address, token_symbol) %}
with
    stablecoin_balances as (
        select 
            block_timestamp
            , t1.contract_address
            , '{{token_symbol}}' as symbol
            , address
            , amount as balance_native
        from {{source('PROD', 'fact_solana_address_balances_by_token')}} t1
        where block_timestamp < to_date(sysdate())
            and lower(t1.contract_address) = lower('{{token_address}}')
            {% if is_incremental() %}
                and block_timestamp > (select dateadd('day', -3, max(date)) from {{ this }}) 
            {% endif %}
    )
    {% if is_incremental() %}
        --Get the most recent data in the existing table
        , stale_stablecoin_balances as (
            select 
                date as block_timestamp
                , t.contract_address
                , t.symbol
                , t.address
                , t.balance_native
            from {{ this }} t
            where date = (select dateadd('day', -3, max(date)) from {{ this }})
        )
    {% endif %}
    , heal_balance_table as (
        -- stablecoin_balances and stale_stablecoin_balances do not over lap
        -- stablecoin balances select every row greater than the most recent date in the table
        -- stale_stablecoin_balances selects the most recent date in the table
        select
            block_timestamp
            , contract_address
            , symbol
            , address
            , balance_native
        from stablecoin_balances
        {% if is_incremental() %}
            union
            select 
                block_timestamp
                , contract_address
                , symbol
                , address
                , balance_native
            from stale_stablecoin_balances
        {% endif %}
    ) 
    -- get the latest balance for each address for each date
    , balances as (
        select 
            block_timestamp::date as date
            , contract_address
            , symbol
            , address
            , balance_native
        from (
            select 
                block_timestamp
                , contract_address
                , symbol
                , address
                , balance_native
                , row_number() over (partition by block_timestamp::date, contract_address, address, symbol order by block_timestamp desc) AS rn
            from heal_balance_table
        )
        where rn = 1
    )
    , date_range as (
        select 
            min(block_timestamp)::date as date
            , contract_address
            , symbol
            , address
        from heal_balance_table
        group by contract_address, address, symbol
        
        union all   
        
        select
            dateadd(day, 1, date) as date
            , contract_address
            , symbol
            , address
        from date_range
        where date < dateadd(day, -1, to_date(sysdate()))
    )
    , historical_supply_by_address_balances as (
        select
            date
            , address
            , contract_address
            , symbol
            , coalesce(
                balance_native, 
                LAST_VALUE(balances.balance_native ignore nulls) over (
                    partition by contract_address, address, symbol
                    order by date
                    rows between unbounded preceding and current row
                ) 
            )  as balance_native
        from date_range
        left join balances using (date, contract_address, symbol, address)
    )
select
    date
    , address
    , contract_address
    , symbol
    , balance_native
    , 'solana' as chain
    , date || '-' || address || '-' || contract_address as unique_id
from historical_supply_by_address_balances
where date < to_date(sysdate())
{% endmacro %}
