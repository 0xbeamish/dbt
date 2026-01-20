{{
    config(
        materialized="table",
        snowflake_warehouse="SUSHISWAP_SM"
    )
}}

-- SushiSwap V3 Factory on Katana: 0x203e8740894c8955cb8950759876d7e7e45e04c1
with
    pools as (
        select
            decoded_log:pool::string as pool,
            decoded_log:token0::string as token0,
            decoded_log:token1::string as token1,
            decoded_log:fee::float as fee
        from {{ ref("fact_katana_decoded_events") }}
        where
            lower(contract_address) = '0x203e8740894c8955cb8950759876d7e7e45e04c1'
            and event_name = 'PoolCreated'
    ),

    all_pool_events as (
        select
            p.pool,
            p.token0,
            p.token1,
            p.fee,
            e.transaction_hash as tx_hash,
            e.block_number,
            e.decoded_log,
            e.block_timestamp,
            e.event_name
        from {{ ref("fact_katana_decoded_events") }} e
        inner join pools p on lower(e.contract_address) = lower(p.pool)
        where e.event_name in ('Mint', 'Burn')
    ),

    mint_and_burn_liquidity as (
        select
            trunc(block_timestamp, 'day') as date,
            tx_hash,
            event_name,
            pool,
            token0,
            case
                when event_name = 'Burn'
                then -decoded_log:amount0::float
                else decoded_log:amount0::float
            end as token0_amount,
            token1,
            case
                when event_name = 'Burn'
                then -decoded_log:amount1::float
                else decoded_log:amount1::float
            end as token1_amount
        from all_pool_events
    ),

    token_metadata as (
        select
            lower(contract_address) as contract_address,
            decimals,
            symbol,
            coingecko_token_id
        from {{ ref("dim_coingecko_token_map") }}
        where chain = 'katana'
    ),

    adjusted_mint_and_burn_liquidity as (
        select
            t1.date,
            t1.tx_hash,
            t1.event_name,
            t1.pool,
            t1.token0,
            t1.token0_amount,
            coalesce(t2.decimals, 18) as token0_decimals,
            t2.symbol as token0_symbol,
            t2.coingecko_token_id as token0_coingecko_id,
            t1.token0_amount / pow(10, coalesce(t2.decimals, 18)) as token0_amount_adj,
            t1.token1,
            t1.token1_amount,
            coalesce(t3.decimals, 18) as token1_decimals,
            t3.symbol as token1_symbol,
            t3.coingecko_token_id as token1_coingecko_id,
            t1.token1_amount / pow(10, coalesce(t3.decimals, 18)) as token1_amount_adj
        from mint_and_burn_liquidity t1
        left join token_metadata t2 on lower(t1.token0) = t2.contract_address
        left join token_metadata t3 on lower(t1.token1) = t3.contract_address
    ),

    token_changes_per_pool_per_day as (
        select
            date,
            pool,
            token0,
            token0_symbol,
            token0_coingecko_id,
            sum(token0_amount_adj) as token0_amount_per_day,
            token1,
            token1_symbol,
            token1_coingecko_id,
            sum(token1_amount_adj) as token1_amount_per_day
        from adjusted_mint_and_burn_liquidity
        group by date, pool, token0, token0_symbol, token0_coingecko_id, token1, token1_symbol, token1_coingecko_id
    ),

    min_date as (
        select min(date) as date, pool, token0, token0_symbol, token0_coingecko_id, token1, token1_symbol, token1_coingecko_id
        from token_changes_per_pool_per_day
        group by pool, token0, token0_symbol, token0_coingecko_id, token1, token1_symbol, token1_coingecko_id
    ),

    date_spine as (
        select dateadd(day, seq4(), (select min(date) from min_date)) as date
        from table(generator(rowcount => 1000))
        where date <= current_date()
    ),

    date_range as (
        select
            d.date,
            m.pool,
            m.token0,
            m.token0_symbol,
            m.token0_coingecko_id,
            0 as token0_amount_per_day,
            m.token1,
            m.token1_symbol,
            m.token1_coingecko_id,
            0 as token1_amount_per_day
        from date_spine d
        cross join min_date m
        where d.date >= m.date
    ),

    token_changes_per_pool_per_day_every_day as (
        select * from date_range
        union all
        select * from token_changes_per_pool_per_day
    ),

    token_cumulative_per_day_raw as (
        select
            date,
            pool,
            token0,
            token0_symbol,
            token0_coingecko_id,
            sum(token0_amount_per_day) over (
                partition by pool order by date
            ) as token0_cumulative,
            token1,
            token1_symbol,
            token1_coingecko_id,
            sum(token1_amount_per_day) over (
                partition by pool order by date
            ) as token1_cumulative
        from token_changes_per_pool_per_day_every_day
    ),

    token_cumulative_per_day as (
        select
            date,
            pool,
            token0,
            token0_symbol,
            token0_coingecko_id,
            max(token0_cumulative) as token0_cumulative,
            token1,
            token1_symbol,
            token1_coingecko_id,
            max(token1_cumulative) as token1_cumulative
        from token_cumulative_per_day_raw
        group by date, pool, token0, token0_symbol, token0_coingecko_id, token1, token1_symbol, token1_coingecko_id
    ),

    average_token_price_per_day as (
        select
            date,
            coingecko_id,
            avg(shifted_token_price_usd) as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        group by date, coingecko_id
    ),

    with_price as (
        select
            t1.date,
            t1.pool,
            t1.token0,
            t1.token0_symbol,
            coalesce(t2.price, 0) as token0_price,
            coalesce(t1.token0_cumulative, 0) as token0_cumulative,
            coalesce(t1.token0_cumulative * t2.price, 0) as token0_amount_usd,
            t1.token1,
            t1.token1_symbol,
            coalesce(t3.price, 0) as token1_price,
            coalesce(t1.token1_cumulative, 0) as token1_cumulative,
            coalesce(t1.token1_cumulative * t3.price, 0) as token1_amount_usd
        from token_cumulative_per_day t1
        left join average_token_price_per_day t2
            on t1.date = t2.date
            and t1.token0_coingecko_id = t2.coingecko_id
        left join average_token_price_per_day t3
            on t1.date = t3.date
            and t1.token1_coingecko_id = t3.coingecko_id
    ),

    viable_pools as (
        select
            date,
            pool,
            token0,
            token0_symbol,
            token0_cumulative as token0_amount_native,
            token0_amount_usd,
            token1,
            token1_symbol,
            token1_cumulative as token1_amount_native,
            token1_amount_usd,
            token0_amount_usd + token1_amount_usd as pool_tvl
        from with_price
        where
            -- Filter out pools where token values are wildly imbalanced (likely bad data)
            abs(
                ln(abs(coalesce(nullif(token0_amount_usd, 0), 1))) / ln(10)
                - ln(abs(coalesce(nullif(token1_amount_usd, 0), 1))) / ln(10)
            ) < 1
    )

select
    date,
    'katana' as chain,
    'sushiswap' as app,
    'v3' as version,
    'DeFi' as category,
    pool,
    token0 as token_0,
    token0_symbol as token_0_symbol,
    token1 as token_1,
    token1_symbol as token_1_symbol,
    sum(pool_tvl) as tvl
from viable_pools
where date is not null
group by date, pool, token_0, token_0_symbol, token_1, token_1_symbol
