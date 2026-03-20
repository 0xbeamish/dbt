{% macro fact_daily_uniswap_v3_fork_tvl_by_pool(token_address, chain, app, version='v3') %}
    with recursive
        pools as (
            select
                decoded_log:"pool"::string as pool,
                decoded_log:"token0"::string as token0,
                decoded_log:"token1"::string as token1,
                decoded_log:"fee"::float as fee
            from
            {% if chain == "arbitrum" %}
                {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "avalanche" %}
                {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "base" %}
                {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "bsc" %}
                {{ source('BSC_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "ethereum" %}
                {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "optimism" %}
                {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "polygon" %}
                {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% endif %}
            where
                contract_address = lower('{{ token_address }}')
                and event_name = 'PoolCreated'
        ),
        all_pool_events as (
            select
                t2.*,
                t1.tx_hash,
                t1.block_number,
                t1.decoded_log,
                t1.block_timestamp,
                t1.event_name
            from
            {% if chain == "arbitrum" %}
                {{ source('ARBITRUM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "avalanche" %}
                {{ source('AVALANCHE_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "base" %}
                {{ source('BASE_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "bsc" %}
                {{ source('BSC_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "ethereum" %}
                {{ source('ETHEREUM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "optimism" %}
                {{ source('OPTIMISM_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% elif chain == "polygon" %}
                {{ source('POLYGON_FLIPSIDE', 'ez_decoded_event_logs') }}
            {% endif %} t1
            inner join pools t2 on lower(t1.contract_address) = lower(t2.pool)
            where
                t1.event_name in ('Mint', 'Burn', 'Swap')
                {% if is_incremental() %}
                    and block_timestamp >= (select max(date) from {{ this }})
                {% endif %}
        ),
        mint_and_burn_and_swap_liquidity as (
            select
                trunc(block_timestamp, 'day') as date,
                tx_hash,
                event_name,
                pool,
                token0,
                case
                    when event_name = 'Burn'
                    then - decoded_log:"amount0"::float
                    else decoded_log:"amount0"::float
                end as token0_amount,
                token1,
                case
                    when event_name = 'Burn'
                    then - decoded_log:"amount1"::float
                    else decoded_log:"amount1"::float
                end as token1_amount
            from all_pool_events
        ),
        adjusted_mint_and_burn_and_swap_liquidity as (
            select
                t1.date,
                t1.tx_hash,
                t1.event_name,
                t1.pool,

                t1.token0,
                t1.token0_amount,
                t2.decimals as token0_decimals,
                t1.token0_amount / pow(10, token0_decimals) as token0_amount_adj,

                t1.token1,
                t1.token1_amount,
                t3.decimals as token1_decimals,
                t1.token1_amount / pow(10, token1_decimals) as token1_amount_adj
            from mint_and_burn_and_swap_liquidity t1
            left join
                {% if chain == "arbitrum" %}
                    {{ source('ARBITRUM_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "avalanche" %}
                    {{ source('AVALANCHE_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "base" %}
                    {{ source('BASE_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "bsc" %}
                    {{ source('BSC_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "ethereum" %}
                    {{ source('ETHEREUM_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "optimism" %}
                    {{ source('OPTIMISM_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "polygon" %}
                    {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }}
                {% endif %} t2
                on lower(t1.token0) = lower(t2.address)
            left join
                {% if chain == "arbitrum" %}
                    {{ source('ARBITRUM_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "avalanche" %}
                    {{ source('AVALANCHE_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "base" %}
                    {{ source('BASE_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "bsc" %}
                    {{ source('BSC_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "ethereum" %}
                    {{ source('ETHEREUM_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "optimism" %}
                    {{ source('OPTIMISM_FLIPSIDE', 'dim_contracts') }}
                {% elif chain == "polygon" %}
                    {{ source('POLYGON_FLIPSIDE', 'dim_contracts') }}
                {% endif %} t3
                on lower(t1.token1) = lower(t3.address)
            where token0_decimals != 0 and token1_decimals != 0
        ),
        token_changes_per_pool_per_day as (
            select
                date,
                pool,
                token0,
                sum(token0_amount_adj) as token0_amount_per_day,
                token1,
                sum(token1_amount_adj) as token1_amount_per_day
            from adjusted_mint_and_burn_and_swap_liquidity
            group by date, pool, token0, token1
        ),
        {% if is_incremental() %}
            prior_state as (
                select
                    pool,
                    token_0 as token0,
                    token_1 as token1,
                    token_0_amount_native as token0_cumulative,
                    token_1_amount_native as token1_cumulative
                from {{ this }}
                where date = dateadd(day, -1, (select max(date) from {{ this }}))
            ),
            min_date as (
                select (select max(date) from {{ this }}) as date, pool, token0, token1
                from prior_state
                union all
                select min(date) as date, t.pool, t.token0, t.token1
                from token_changes_per_pool_per_day t
                left join prior_state ps on lower(t.pool) = lower(ps.pool)
                where ps.pool is null
                group by t.pool, t.token0, t.token1
            ),
        {% else %}
            min_date as (
                select min(date) as date, pool, token0, token1
                from token_changes_per_pool_per_day
                group by pool, token0, token1
            ),
        {% endif %}
        date_range as (
            select
                date,
                pool,
                token0,
                0 as token0_amount_per_day,
                token1,
                0 as token1_amount_per_day
            from min_date
            union all
            select
                dateadd(day, 1, date),
                pool,
                token0,
                token0_amount_per_day,
                token1,
                token1_amount_per_day
            from date_range
            where date < to_date(sysdate())
        ),
        token_changes_per_pool_per_day_every_day as (
            select *
            from date_range
            union all
            select *
            from token_changes_per_pool_per_day
        ),
        {% if is_incremental() %}
            token_cumulative_per_day_raw as (
                select
                    t1.date,
                    t1.pool,
                    t1.token0,
                    coalesce(ps.token0_cumulative, 0) + sum(t1.token0_amount_per_day) over (
                        partition by t1.pool order by t1.date
                    ) as token0_cumulative,
                    t1.token1,
                    coalesce(ps.token1_cumulative, 0) + sum(t1.token1_amount_per_day) over (
                        partition by t1.pool order by t1.date
                    ) as token1_cumulative
                from token_changes_per_pool_per_day_every_day t1
                left join prior_state ps on lower(t1.pool) = lower(ps.pool)
            ),
        {% else %}
            token_cumulative_per_day_raw as (
                select
                    date,
                    pool,
                    token0,
                    sum(token0_amount_per_day) over (
                        partition by pool order by date
                    ) as token0_cumulative,
                    token1,
                    sum(token1_amount_per_day) over (
                        partition by pool order by date
                    ) as token1_cumulative
                from token_changes_per_pool_per_day_every_day
            ),
        {% endif %}
        token_cumulative_per_day as (
            select *
            from token_cumulative_per_day_raw
            group by date, pool, token0, token0_cumulative, token1, token1_cumulative
        ),
        average_token_price_per_day as (
            select trunc(hour, 'day') as date, token_address, symbol, avg(price) as price
            from
            {% if chain == "arbitrum" %}
                {{ source('ARBITRUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% elif chain == "avalanche" %}
                {{ source('AVALANCHE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% elif chain == "base" %}
                {{ source('BASE_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% elif chain == "bsc" %}
                {{ source('BSC_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% elif chain == "ethereum" %}
                {{ source('ETHEREUM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% elif chain == "optimism" %}
                {{ source('OPTIMISM_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% elif chain == "polygon" %}
                {{ source('POLYGON_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            {% endif %}
            group by date, token_address, symbol
        ),
        with_price as (
            select
                t1.date,
                pool,
                token0,
                t2.symbol as token0_symbol,
                coalesce(t2.price, 0) as token0_price,
                coalesce(token0_cumulative, 0) as token0_cumulative,
                coalesce(token0_cumulative * token0_price, 0) as token0_amount_usd,
                token1,
                t3.symbol as token1_symbol,
                coalesce(t3.price, 0) as token1_price,
                coalesce(token1_cumulative, 0) as token1_cumulative,
                coalesce(token1_cumulative * token1_price, 0) as token1_amount_usd
            from token_cumulative_per_day t1
            left join
                average_token_price_per_day t2
                on t1.date = t2.date
                and lower(t1.token0) = lower(t2.token_address)
            left join
                average_token_price_per_day t3
                on t1.date = t3.date
                and lower(t1.token1) = lower(t3.token_address)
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
                abs(
                    ln(abs(coalesce(nullif(token0_amount_usd, 0), 1))) / ln(10)
                    - ln(abs(coalesce(nullif(token1_amount_usd, 0), 1))) / ln(10)
                )
                < 1
        )
    select
        date,
        '{{ chain }}' as chain,
        '{{ app }}' as app,
        '{{ version }}' as version,
        'DeFi' as category,
        pool,
        token0 as token_0,
        token0_symbol as token_0_symbol,
        token1 as token_1,
        token1_symbol as token_1_symbol,
        sum(token0_amount_native) as token_0_amount_native,
        sum(token0_amount_usd) as token_0_amount_usd,
        sum(token1_amount_native) as token_1_amount_native,
        sum(token1_amount_usd) as token_1_amount_usd,
        sum(pool_tvl) as tvl
    from viable_pools
    where date is not null
    group by date, pool, token_0, token_0_symbol, token_1, token_1_symbol
    qualify row_number() over (partition by date, pool, token_0, token_1 order by tvl desc) = 1
{% endmacro %}
