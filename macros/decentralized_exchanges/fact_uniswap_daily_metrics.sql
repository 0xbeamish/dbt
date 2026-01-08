{% macro fact_daily_uniswap_fork_trading_vol_fees_traders_by_pool(
        chain, app, version, source_table
) %}

    {% set _version = version.lower() %}
    with
        {% if chain == 'avalanche' %}
            prices as ({{get_coingecko_price_with_latest("avalanche-2")}})
        {% elif chain == 'polygon' %}
            prices as ({{get_coingecko_price_with_latest("polygon-ecosystem-token")}})
        {% else %}
            prices as ({{get_coingecko_price_with_latest("ethereum")}})
        {% endif %}
    , fee_tier_map as (
        -- https://docs.uniswap.org/contracts/protocol-fee/fee-setting-rational
        SELECT * FROM 
            VALUES
                ('v3', '0.0001', 0.25),
                ('v3', '0.0005', 0.25),
                ('v3', '0.003', 0.1666667),
                ('v3', '0.01', 0.1666667),
                ('v2', '0.003', 0.1666667)
        AS fees(version, fee_tier, protocol_fee)
    )
    select
        swaps.block_timestamp::date as date,
        '{{ chain }}' as chain,
        '{{ app }}' as app,
        '{{ _version }}' as version,
        'DeFi' as category,
        swaps.pool,
        swaps.token_0,
        swaps.token_0_symbol,
        swaps.token_1,
        swaps.token_1_symbol,
        {% if app == 'uniswap' %}
            AVG(swaps.fee_percent) as fee_percent,
        {% endif %}
        sum(swaps.trading_volume) as trading_volume,
        sum(swaps.trading_fees) as trading_fees,
        {% if app == 'uniswap' %}
            sum(swaps.token_0_volume_native) as token_0_volume_native,
            sum(swaps.token_1_volume_native) as token_1_volume_native,
            SUM(swaps.token_fee_amount_native) as token_fee_amount_native,
            swaps.token_fee_amount_native_symbol,
        {% endif %}
        count(distinct
            case
                when swaps.sender not in (select pool from {{ ref(source_table) }}) then swaps.sender
                else null
            end
        ) as unique_traders,
        sum(coalesce(swaps.gas_cost_native, 0)) as gas_cost_native,
        sum(coalesce(swaps.gas_cost_native * prices.price, 0)) as gas_cost_usd
        {% if app == 'uniswap' %}
        , case when swaps.block_timestamp::date >= '2025-12-27' then -- TODO update this when v3 fee switch is implemented on other chains
                case when swaps.version = 'v3'  
                        and '{{ chain }}' = 'ethereum' -- Initial v3 rollout is only on Ethereum
                        and lower(swaps.token_0 || swaps.token_1) in (select lower(token0 || token1) from {{ ref('uni_v3_pairs_initial_fee_rollout') }}) -- and on certain pools available here https://github.com/Uniswap/protocol-fees/blob/main/merkle-generator/data/merkle-tree.json
                        then fee_tier_map.protocol_fee
                     when swaps.version = 'v2' then fee_tier_map.protocol_fee -- v2 fee switch was rolled out everywhere
                     else 0
                end
            else 0 end as protocol_fee_pct_adjusted
        , sum(swaps.trading_fees * protocol_fee_pct_adjusted) as revenue
        , SUM(swaps.token_fee_amount_native * protocol_fee_pct_adjusted) as revenue_native
        , sum(swaps.trading_fees * (1 - protocol_fee_pct_adjusted)) as lp_fee_allocation
        , sum(swaps.token_fee_amount_native * (1 - protocol_fee_pct_adjusted)) as lp_fee_allocation_native
        {% endif %}
    from {{ ref(source_table) }} swaps
    left join prices on swaps.block_timestamp::date = prices.date
    {% if app == 'uniswap' %}
    left join fee_tier_map on fee_tier_map.version = swaps.version and fee_tier_map.fee_tier = swaps.fee_percent
    {% endif %}
    where swaps.block_timestamp::date is not null
    group by
        swaps.block_timestamp::date,
        swaps.pool,
        swaps.token_0,
        swaps.token_0_symbol,
        swaps.token_1,
        swaps.token_1_symbol
        {% if app == 'uniswap' %}
        , swaps.token_fee_amount_native_symbol
        , protocol_fee_pct_adjusted
        {% endif %}
{% endmacro %}