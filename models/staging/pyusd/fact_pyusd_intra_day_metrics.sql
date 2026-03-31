{{ config(
    materialized='incremental', 
    snowflake_warehouse='PYUSD', 
    tags=["realtime"], 
    group="realtime",
    unique_key=["date", "chain"]
) }}

with
    pyusd_transfers as (
        select 
            block_timestamp::date as date,  -- Add date column
            'ethereum' as chain,
            sum(amount_raw/1e6) as amount_native,
            sum(case 
                when from_address = '0x0000000000000000000000000000000000000000' then amount_native
                when to_address = '0x0000000000000000000000000000000000000000' then -amount_native  -- Burns should be negative
                else 0
            end) as inflow
        from {{ ref("fact_ethereum_token_transfers") }}
        where lower(contract_address) = lower('0x6c3ea9036406852006290770BEdFcAbA0e23A0e8')
        {% if is_incremental() %}
            and block_timestamp::date > (select dateadd('day', -1, max(date)) from {{ this }})
        {% endif %}
        group by 1, 2
        union all
        select 
            block_timestamp::date as date,
            'solana' as chain,
            sum(amount_native) as amount_native,
            sum(case 
                when from_address = '1nc1nerator11111111111111111111111111111111' then amount_native
                when to_address = '1nc1nerator11111111111111111111111111111111' then -amount_native
                else 0
            end) as inflow
        from {{ ref("fact_solana_token_transfers") }}
        where contract_address = '2b1kV6DkPAnxd5ixfnxCpjxmKwqjjaYmCZfHsFu24GXo'
        {% if is_incremental() %}
            and block_timestamp::date > (select dateadd('day', -1, max(date)) from {{ this }})
        {% endif %}
        group by 1, 2
        union all
        select 
            block_timestamp::date as date,
            'arbitrum' as chain,
            sum(amount_raw/1e6) as amount_native,
            sum(case 
                when from_address = '0x0000000000000000000000000000000000000000' then amount_native
                when to_address = '0x0000000000000000000000000000000000000000' then -amount_native
                else 0
            end) as inflow
        from {{ ref("fact_arbitrum_token_transfers") }}
        where lower(contract_address) = lower('0x46850aD61C2B7d64d08c9C754F45254596696984')
        {% if is_incremental() %}
            and block_timestamp::date > (select dateadd('day', -1, max(date)) from {{ this }})
        {% endif %}
        group by 1, 2
    )
    {% if is_incremental() %}
    -- Get the most recent supply data for forward filling
    , stale_supply as (
        select 
            date,
            chain,
            stablecoin_transfer_volume,
            stablecoin_total_supply
        from {{ this }}
        where date = (select dateadd('day', -1, max(date)) from {{ this }})
    )
    {% endif %}
    
select
    date,
    chain,
    amount_native as stablecoin_transfer_volume,
    sum(inflow) over (partition by chain order by date) + 
    {% if is_incremental() %}
        coalesce((select max(stablecoin_total_supply) from stale_supply where stale_supply.chain = pyusd_transfers.chain), 0)
    {% else %}
        0
    {% endif %} as stablecoin_total_supply
from pyusd_transfers