{% macro get_coingecko_price_with_latest(coingecko_id) %}
    with
    historical_prices as (
        select date as date, shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        where coingecko_id = '{{ coingecko_id }}'
            and date < dateadd(day, -1, to_date(sysdate()))
    ),
    latest_historical_price as (
        select shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        where coingecko_id = '{{ coingecko_id }}'
        qualify row_number() over (order by date desc) = 1
    ),
    realtime_price as (
        select token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        where token_id = '{{ coingecko_id }}'
            and token_current_price is not null
        limit 1
    )
    select date, price from historical_prices

    union

    select dateadd('day', -1, to_date(sysdate())) as date,
           coalesce(
               (select price from realtime_price),
               (select price from latest_historical_price)
           ) as price
{% endmacro %}


{% macro get_coingecko_price_with_current_day(coingecko_id) %}
    with
    historical_prices as (
        select date as date, shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        where coingecko_id = '{{ coingecko_id }}'
            and date < dateadd(day, -1, to_date(sysdate()))
    ),
    latest_historical_price as (
        select shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        where coingecko_id = '{{ coingecko_id }}'
        qualify row_number() over (order by date desc) = 1
    ),
    realtime_price as (
        select token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        where token_id = '{{ coingecko_id }}'
            and token_current_price is not null
        limit 1
    ),
    forward_fill_price as (
        select coalesce(
            (select price from realtime_price),
            (select price from latest_historical_price)
        ) as price
    )
    select date, price from historical_prices

    union

    select dateadd('day', -1, to_date(sysdate())) as date, price
    from forward_fill_price

    union

    select to_date(sysdate()) as date, price
    from forward_fill_price
{% endmacro %}

{% macro get_multiple_coingecko_price_with_latest_by_ids(coingecko_ids) %}
    with
    historical_prices as (
        select date as date, shifted_token_price_usd as price, coingecko_id
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        where
            coingecko_id in (
                {% for coingecko_id in coingecko_ids %}
                    '{{coingecko_id}}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
            and date < dateadd(day, -1, to_date(sysdate()))
    ),
    latest_historical as (
        select coingecko_id, shifted_token_price_usd as latest_price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        where
            coingecko_id in (
                {% for coingecko_id in coingecko_ids %}
                    '{{coingecko_id}}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
        qualify row_number() over (partition by coingecko_id order by date desc) = 1
    ),
    realtime_prices as (
        select token_id as coingecko_id, token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        where
            token_id in (
                {% for coingecko_id in coingecko_ids %}
                    '{{coingecko_id}}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
            and token_current_price is not null
    )
    select date, price, coingecko_id from historical_prices

    union

    select dateadd('day', -1, to_date(sysdate())) as date,
           coalesce(rp.price, lh.latest_price) as price,
           lh.coingecko_id
    from latest_historical lh
    left join realtime_prices rp on lh.coingecko_id = rp.coingecko_id

    union

    select to_date(sysdate()) as date,
           coalesce(rp.price, lh.latest_price) as price,
           lh.coingecko_id
    from latest_historical lh
    left join realtime_prices rp on lh.coingecko_id = rp.coingecko_id
{% endmacro %}


{% macro get_multiple_coingecko_price_with_latest(chain) %}
    with
    -- Historical prices (excluding yesterday and today for performance)
    historical_prices as (
        select date as date, contract_address, decimals, symbol, shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on coingecko_id = coingecko_token_id
        where
            chain = '{{ chain }}'
            and date < dateadd(day, -1, to_date(sysdate()))
    ),
    -- Latest available historical price per token (for forward-filling)
    latest_historical as (
        select
            contract_address,
            decimals,
            symbol,
            shifted_token_price_usd as latest_price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on coingecko_id = coingecko_token_id
        where chain = '{{ chain }}'
        qualify row_number() over (partition by contract_address order by date desc) = 1
    ),
    -- Realtime prices (when available)
    realtime_prices as (
        select contract_address, decimals, symbol, token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on token_id = coingecko_token_id
        where chain = '{{ chain }}'
            and token_current_price is not null
    ),
    chain_prices as (
        -- Historical prices (all dates)
        select date, contract_address, decimals, symbol, price
        from historical_prices

        union

        -- Yesterday: prefer realtime, fallback to latest historical
        select
            dateadd('day', -1, to_date(sysdate())) as date,
            lh.contract_address,
            lh.decimals,
            lh.symbol,
            coalesce(rp.price, lh.latest_price) as price
        from latest_historical lh
        left join realtime_prices rp on lh.contract_address = rp.contract_address

        union

        -- Today: prefer realtime, fallback to latest historical
        select
            to_date(sysdate()) as date,
            lh.contract_address,
            lh.decimals,
            lh.symbol,
            coalesce(rp.price, lh.latest_price) as price
        from latest_historical lh
        left join realtime_prices rp on lh.contract_address = rp.contract_address
    )
    select
        date,
        contract_address,
        max(decimals) as decimals,
        max(symbol) as symbol,
        max(price) as price
    from chain_prices
    where price is not null
    group by date, contract_address
{% endmacro %}

{% macro get_coingecko_prices_on_chains(chains) %}
    with
    -- Historical prices (excluding yesterday and today for performance)
    historical_prices as (
        select date as date, chain, contract_address, decimals, symbol, shifted_token_price_usd as price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on coingecko_id = coingecko_token_id
        where
            chain in  (
                {% for chain in chains %}
                    '{{chain}}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
            and date < dateadd(day, -1, to_date(sysdate()))
    ),
    -- Latest available historical price per token (for forward-filling)
    latest_historical as (
        select
            chain,
            contract_address,
            decimals,
            symbol,
            shifted_token_price_usd as latest_price
        from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on coingecko_id = coingecko_token_id
        where
            chain in  (
                {% for chain in chains %}
                    '{{chain}}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
        qualify row_number() over (partition by chain, contract_address order by date desc) = 1
    ),
    -- Realtime prices (when available)
    realtime_prices as (
        select chain, contract_address, decimals, symbol, token_current_price as price
        from {{ ref("fact_coingecko_token_realtime_data") }}
        inner join {{ ref('dim_coingecko_token_map')}}
            on token_id = coingecko_token_id
        where
            chain in  (
                {% for chain in chains %}
                    '{{chain}}' {% if not loop.last %},{% endif %}
                {% endfor %}
            )
            and token_current_price is not null
    ),
    prices_by_chain as (
        -- Historical prices (all dates)
        select date, chain, contract_address, decimals, symbol, price
        from historical_prices

        union

        -- Yesterday: prefer realtime, fallback to latest historical
        select
            dateadd('day', -1, to_date(sysdate())) as date,
            lh.chain,
            lh.contract_address,
            lh.decimals,
            lh.symbol,
            coalesce(rp.price, lh.latest_price) as price
        from latest_historical lh
        left join realtime_prices rp on lh.chain = rp.chain and lh.contract_address = rp.contract_address

        union

        -- Today: prefer realtime, fallback to latest historical
        select
            to_date(sysdate()) as date,
            lh.chain,
            lh.contract_address,
            lh.decimals,
            lh.symbol,
            coalesce(rp.price, lh.latest_price) as price
        from latest_historical lh
        left join realtime_prices rp on lh.chain = rp.chain and lh.contract_address = rp.contract_address
    )
    select
        date,
        chain,
        contract_address,
        max(decimals) as decimals,
        max(symbol) as symbol,
        max(price) as price
    from prices_by_chain
    where price is not null
    group by date, chain, contract_address
{% endmacro %}