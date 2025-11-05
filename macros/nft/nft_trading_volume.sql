{% macro nft_trading_volume(chain) %}
    {% if chain == "solana" %}
        select
            block_timestamp::date as date,
            '{{ chain }}' as chain,
            sum(coalesce(price_usd, 0)) nft_trading_volume
        from {{ source('SOLANA_FLIPSIDE_NFT', 'ez_nft_sales') }}
        left join
            ({{ get_coingecko_price_with_latest("solana") }}) prices
            on block_timestamp::date = prices.date
        where program_id != 'TSWAPaqyCSx2KABk68Shruf4rp7CxcNi8hAsbdwmHbN' -- bug in data where sales_amount is not the actual sales amount
        group by block_timestamp::date
        order by date desc
    {% elif chain == "flow" %}
        select
            block_timestamp::date as date,
            '{{ chain }}' as chain,
            sum(coalesce(t1.price * t2.price, 0)) nft_trading_volume
        from {{ source('FLOW_FLIPSIDE_NFT', 'ez_nft_sales') }} t1
        left join
            (
                select hour::date as date, token_address as token_contract, avg(price) as price
                from {{ source('FLOW_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
                group by date, token_contract
            ) t2
            on block_timestamp::date = t2.date
            and lower(currency) = lower(token_contract)
        where block_timestamp::date is not null
        group by block_timestamp::date
        order by date desc
    {% else %}
        select
            '{{ chain }}' as chain,
            block_timestamp::date as date,
            sum(coalesce(price_usd, 0)) nft_trading_volume
        {% if chain == "arbitrum" %}
            from {{ source('ARBITRUM_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% elif chain == "avalanche" %}
            from {{ source('AVALANCHE_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% elif chain == "base" %}
            from {{ source('BASE_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% elif chain == "bsc" %}
            from {{ source('BSC_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% elif chain == "ethereum" %}
            from {{ source('ETHEREUM_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% elif chain == "optimism" %}
            from {{ source('OPTIMISM_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% elif chain == "polygon" %}
            from {{ source('POLYGON_FLIPSIDE_NFT', 'ez_nft_sales') }}
        {% endif %}
        where block_timestamp is not null
        group by date
        order by date desc
    {% endif %}
{% endmacro %}
