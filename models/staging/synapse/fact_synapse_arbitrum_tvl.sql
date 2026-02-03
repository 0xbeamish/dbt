{{
    config(
        materialized="incremental",
        unique_key="unique_id",
        snowflake_warehouse="ARBITRUM_TVL_WH",
    )
}}

-- Synapse Arbitrum TVL
-- Self-contained model following DefiLlama methodology
-- Source: https://github.com/DefiLlama/DefiLlama-Adapters/blob/main/projects/synapse/config.js
--
-- Addresses:
--   Bridge: 0x6F4e8eBa4D337f874Ab57478AcC2Cb5BACdc19c9 (holds GMX, native ETH)
--   nETH Pool: 0xa067668661C84476aFcDc6fA5D758C4c01C34352 (WETH)
--   nUSD Pool: 0x9Dd329F5411466d9e0C488fF72519CA9fEf0cb40 (USDT, USDC)
--   nUSD Pool V2: 0x0Db3FE3B770c95A0B99D1Ed6F2627933466c0Dd8 (USDT, USDC, MIM)

with synapse_addresses as (
    select address from (
        values
            ('0x6f4e8eba4d337f874ab57478acc2cb5bacdc19c9'),  -- Bridge
            ('0xa067668661c84476afcdc6fa5d758c4c01c34352'),  -- nETH Pool
            ('0x9dd329f5411466d9e0c488ff72519ca9fef0cb40'),  -- nUSD Pool
            ('0x0db3fe3b770c95a0b99d1ed6f2627933466c0dd8')   -- nUSD Pool V2
    ) as t(address)
),

token_metadata as (
    select
        contract_address,
        decimals
    from {{ ref("dim_coingecko_token_map") }}
    where chain = 'arbitrum'
),

address_balances as (
    select
        ab.address,
        lower(ab.contract_address) as contract_address,
        -- Map native_token and nETH to WETH for price lookups (same price as ETH)
        case
            when lower(ab.contract_address) = 'native_token' then '0x82af49447d8a07e3bd95bd0d56f35241523fbab1'
            when lower(ab.contract_address) = '0x3ea9b0ab55f34fb188824ee288ceaefc63cf908e' then '0x82af49447d8a07e3bd95bd0d56f35241523fbab1'  -- nETH -> WETH
            else lower(ab.contract_address)
        end as price_contract_address,
        block_timestamp,
        balance_token as balance_raw,
        coalesce(tm.decimals, 18) as decimals,  -- Default 18 for native ETH
        case
            -- native_token balances are already in native units (not wei)
            when lower(ab.contract_address) = 'native_token' then balance_token
            else balance_token / pow(10, coalesce(tm.decimals, 18))
        end as balance_native
    from {{ ref("fact_arbitrum_address_balances_by_token") }} ab
    inner join synapse_addresses sa
        on lower(ab.address) = sa.address
    left join token_metadata tm
        on lower(ab.contract_address) = lower(tm.contract_address)
    where block_timestamp < to_date(sysdate())
    {% if is_incremental() %}
        and block_timestamp > (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
),

{% if is_incremental() %}
stale_balances as (
    select
        date as block_timestamp,
        contract_address,
        case
            when lower(contract_address) = 'native_token' then '0x82af49447d8a07e3bd95bd0d56f35241523fbab1'
            when lower(contract_address) = '0x3ea9b0ab55f34fb188824ee288ceaefc63cf908e' then '0x82af49447d8a07e3bd95bd0d56f35241523fbab1'  -- nETH -> WETH
            else lower(contract_address)
        end as price_contract_address,
        address,
        balance_raw,
        balance_native
    from {{ this }}
    where date = (select dateadd('day', -3, max(date)) from {{ this }})
),
{% endif %}

heal_balance_table as (
    select
        block_timestamp,
        contract_address,
        price_contract_address,
        address,
        balance_raw,
        balance_native
    from address_balances
    {% if is_incremental() %}
        union
        select
            block_timestamp,
            contract_address,
            price_contract_address,
            address,
            balance_raw,
            balance_native
        from stale_balances
    {% endif %}
),

balances as (
    select
        block_timestamp::date as date,
        contract_address,
        price_contract_address,
        address,
        balance_raw,
        balance_native
    from (
        select
            block_timestamp,
            contract_address,
            price_contract_address,
            address,
            balance_raw,
            balance_native,
            row_number() over (partition by block_timestamp::date, contract_address, address order by block_timestamp desc) as rn
        from heal_balance_table
    )
    where rn = 1
),

date_range as (
    select
        min(block_timestamp)::date as date,
        contract_address,
        price_contract_address,
        address
    from heal_balance_table
    group by contract_address, price_contract_address, address

    union all

    select
        dateadd(day, 1, date) as date,
        contract_address,
        price_contract_address,
        address
    from date_range
    where date < dateadd(day, -1, to_date(sysdate()))
),

historical_balances as (
    select
        date,
        address,
        contract_address,
        price_contract_address,
        coalesce(
            balance_raw,
            last_value(balances.balance_raw ignore nulls) over (
                partition by contract_address, address
                order by date
                rows between unbounded preceding and current row
            )
        ) as balance_raw,
        coalesce(
            balance_native,
            last_value(balances.balance_native ignore nulls) over (
                partition by contract_address, address
                order by date
                rows between unbounded preceding and current row
            )
        ) as balance_native
    from date_range
    left join balances using (date, contract_address, price_contract_address, address)
),

prices as (
    select
        date_trunc('day', hour)::date as date,
        lower(token_address) as contract_address,
        symbol,
        avg(price) as price
    from {{ source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
    group by 1, 2, 3
),

tvl_with_prices as (
    select
        hb.date,
        hb.contract_address,
        coalesce(p.symbol,
            case
                when hb.contract_address = '0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9' then 'USDT'
                when hb.contract_address = '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8' then 'USDC'
                else 'ETH'
            end
        ) as symbol,
        hb.address,
        coalesce(p.price,
            case
                -- Default stablecoins to $1
                when hb.contract_address in ('0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9', '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8') then 1
                else null
            end
        ) as price,
        hb.balance_raw,
        hb.balance_native,
        hb.balance_native * coalesce(p.price,
            case
                when hb.contract_address in ('0xfd086bc7cd5c481dcc9c85ebe478a1c0b69fcbb9', '0xff970a61a04b1ca14834a43f5de4533ebddb5cc8') then 1
                else null
            end
        ) as balance_usd,
        'synapse' as protocol,
        'arbitrum' as chain,
        hb.date || '-' || hb.address || '-' || hb.contract_address as unique_id
    from historical_balances hb
    left join prices p
        on hb.date = p.date
        and hb.price_contract_address = p.contract_address
)

select
    date,
    contract_address,
    symbol,
    address,
    balance_raw,
    balance_native,
    price,
    balance_usd,
    protocol,
    chain,
    unique_id
from tvl_with_prices
