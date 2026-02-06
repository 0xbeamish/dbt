{{
    config(
        materialized="incremental",
        snowflake_warehouse="EULER",
        unique_key=["date", "chain"],
        incremental_strategy="merge"
    )
}}

with ethereum_buybacks as (
    select
        block_timestamp,
        tx_hash,
        event_index,
        'ethereum' as chain,
        lower('0xd9fcd98c322942075a5c3860693e9f4f03aae07b') as token_address,
        PC_DBT_DB.PROD.HEX_TO_INT(data)::float / 1e18 as eul_amount
    from {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
    where contract_address = lower('0xFcd3Db06EA814eB21C84304fC7F90798C00D1e32')
        and topics[0]::string = '0xd0c183be209f70036b50de16805d88249019e1288d7b77ef877710999c0d08e6'
        {% if is_incremental() %}
        and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
),

arbitrum_buybacks as (
    select
        block_timestamp,
        tx_hash,
        event_index,
        'arbitrum' as chain,
        lower('0xd9fcd98c322942075a5c3860693e9f4f03aae07b') as token_address,
        PC_DBT_DB.PROD.HEX_TO_INT(data)::float / 1e18 as eul_amount
    from {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
    where contract_address = lower('0xA1585dc7Cd4EF33f7a855fDE39771b37838B0bFE')
        and topics[0]::string = '0xd0c183be209f70036b50de16805d88249019e1288d7b77ef877710999c0d08e6'
        {% if is_incremental() %}
        and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
),

base_buybacks as (
    select
        block_timestamp,
        tx_hash,
        event_index,
        'base' as chain,
        lower('0xd9fcd98c322942075a5c3860693e9f4f03aae07b') as token_address,
        PC_DBT_DB.PROD.HEX_TO_INT(data)::float / 1e18 as eul_amount
    from {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
    where contract_address = lower('0xbF4906E2F20362c3d746F7eFfF54abB8282902ed')
        and topics[0]::string = '0xd0c183be209f70036b50de16805d88249019e1288d7b77ef877710999c0d08e6'
        {% if is_incremental() %}
        and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
),

avalanche_buybacks as (
    select
        block_timestamp,
        tx_hash,
        event_index,
        'avalanche' as chain,
        lower('0xd9fcd98c322942075a5c3860693e9f4f03aae07b') as token_address,
        PC_DBT_DB.PROD.HEX_TO_INT(data)::float / 1e18 as eul_amount
    from {{ source('AVALANCHE_FLIPSIDE', 'fact_event_logs') }}
    where contract_address = lower('0x95F21cD90057BBdC6fAc3f9b94D06b53C24B278c')
        and topics[0]::string = '0xd0c183be209f70036b50de16805d88249019e1288d7b77ef877710999c0d08e6'
        {% if is_incremental() %}
        and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
),

bsc_buybacks as (
    select
        block_timestamp,
        tx_hash,
        event_index,
        'bsc' as chain,
        lower('0xd9fcd98c322942075a5c3860693e9f4f03aae07b') as token_address,
        PC_DBT_DB.PROD.HEX_TO_INT(data)::float / 1e18 as eul_amount
    from {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
    where contract_address = lower('0xE7Ef8C7CcB6aa81e366f0A0ccd89A298d9893E83')
        and topics[0]::string = '0xd0c183be209f70036b50de16805d88249019e1288d7b77ef877710999c0d08e6'
        {% if is_incremental() %}
        and block_timestamp >= (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
),

-- Union all chains
all_buybacks as (
    select * from ethereum_buybacks
    union all
    select * from arbitrum_buybacks
    union all
    select * from base_buybacks
    union all
    select * from avalanche_buybacks
    union all
    select * from bsc_buybacks
),

daily_buybacks as (
    select
        block_timestamp::date as date,
        chain,
        token_address,
        sum(eul_amount) as buybacks_native
    from all_buybacks
    group by 1, 2, 3
),

-- Get EUL price for USD conversion
eul_prices as (
    {{ get_coingecko_metrics('euler') }}
),

-- Join with prices
buybacks_with_prices as (
    select
        db.date,
        db.chain,
        db.token_address,
        db.buybacks_native,
        db.buybacks_native * coalesce(ep.price, 0) as buybacks
    from daily_buybacks db
    left join eul_prices ep
        on db.date = ep.date
),

-- Create date spine with all chain combinations from first buyback to today
date_chain_spine as (
    select
        ds.date,
        c.chain,
        c.token_address
    from (
        select distinct
            date
        from (
            select dateadd(day, seq.seq, min_date) as date
            from (select min(date) as min_date from buybacks_with_prices) as start_date,
            (select row_number() over (order by null) - 1 as seq
             from table(generator(rowcount => 10000))) as seq
            where dateadd(day, seq.seq, min_date) <= current_date()
        )
    ) ds
    cross join (
        select distinct chain, token_address
        from buybacks_with_prices
    ) c
)

-- Final output with date spine + coalesce
select
    dcs.date,
    dcs.chain,
    dcs.token_address,
    coalesce(bwp.buybacks_native, 0) as buybacks_native,
    coalesce(bwp.buybacks, 0) as buybacks
from date_chain_spine dcs
left join buybacks_with_prices bwp
    on dcs.date = bwp.date
    and dcs.chain = bwp.chain
order by dcs.date, dcs.chain
