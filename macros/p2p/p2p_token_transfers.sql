{% macro p2p_token_transfers(chain) %}
    WITH {% if chain == "near" %}
        distinct_peer_address AS (
            SELECT
                address
            FROM
                {{ ref(
                    "dim_" ~ chain ~ "_eoa_addresses"
                ) }}
        ),
        transfers AS (
            SELECT
                block_timestamp,
                block_id AS block_number,
                tx_hash,
                ez_token_transfers_id AS INDEX,
                from_address,
                to_address,
                coalesce(amount_raw_precise/pow(10, t5.decimals), 0) as amount,
                t1.contract_address as token_address,
                coalesce((amount_raw_precise/pow(10, t5.decimals)) * price, 0) as amount_usd
            from {{ source('NEAR_FLIPSIDE', 'ez_token_transfers') }} t1
            inner join distinct_peer_address t2 on lower(to_address) = lower(t2.address)
            inner join distinct_peer_address t3 on lower(from_address) = lower(t3.address)
            inner join (
                select
                    hour::date as date,
                    token_address,
                    max(decimals) as decimals,
                    avg(price) as price
                from {{ source('NEAR_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
                group by 1, 2
            ) t5 on t5.token_address = t1.contract_address and block_timestamp::date = t5.date
            where from_address != to_address and transfer_type = 'nep141'
                and from_address is not null and to_address is not null
                and from_address <> 'system' and to_address <> 'system'
                {% if is_incremental() %}
                    and block_timestamp >= (
                        select dateadd('day', -3, max(block_timestamp))
                        from {{ this }}
                    )
                {% endif %}
        )
    {% elif chain == "solana" %}
        token_prices as (
            select
                hour::date as date,
                token_address,
                avg(price) as price
            from {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
            group by date, token_address
        ),
        distinct_peer_address as (
            select address
            from {{ ref("dim_" ~ chain ~ "_eoa_addresses") }}
        ),
        transfers as (
            select
                t2.block_timestamp,
                t1.block_id as block_number,
                t1.tx_id as tx_hash,
                t1.index,
                t1.tx_from as from_address,
                t1.tx_to as to_address,
                t1.amount,
                mint as token_address,
                coalesce(amount * price, 0) as amount_usd
            from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }} t1
            inner join {{ source('SOLANA_FLIPSIDE', 'fact_blocks') }} t2 using(block_id)
            inner join distinct_peer_address t3 on lower(to_address) = lower(t3.address)
            inner join distinct_peer_address t4 on lower(from_address) = lower(t4.address)
            left join token_prices t5 on t1.mint = t5.token_address and t2.block_timestamp::date = t5.date
            where mint <> 'So11111111111111111111111111111111111111112'
                and t1.tx_from != t1.tx_to
                and lower(t1.tx_from) != lower('1nc1nerator11111111111111111111111111111111') -- Burn address of solana
                and lower(t1.tx_to) != lower('1nc1nerator11111111111111111111111111111111')
                {% if is_incremental() %}
                    and block_timestamp >= (
                        select dateadd('day', -3, max(block_timestamp))
                        from {{ this }}
                    )
                {% endif %}
        )
    {% else %}
        distinct_contracts as (
            select contract_address
            from {{ ref("dim_" ~ chain ~ "_contract_addresses") }}
        ),
        transfers as (
            {% if chain == "arbitrum" %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    event_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount,
                    contract_address as token_address,
                    amount_usd
                from {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
                where not to_address in (select contract_address from distinct_contracts)
                    and not from_address in (select contract_address from distinct_contracts)
                    and to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(block_timestamp))
                            from {{ this }}
                        )
                    {% endif %}
            {% elif chain == "avalanche" %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    event_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount,
                    contract_address as token_address,
                    amount_usd
                from {{ source('AVALANCHE_FLIPSIDE', 'ez_token_transfers') }}
                where not to_address in (select contract_address from distinct_contracts)
                    and not from_address in (select contract_address from distinct_contracts)
                    and to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(block_timestamp))
                            from {{ this }}
                        )
                    {% endif %}
            {% elif chain == "base" %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    event_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount,
                    contract_address as token_address,
                    amount_usd
                from {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}
                where not to_address in (select contract_address from distinct_contracts)
                    and not from_address in (select contract_address from distinct_contracts)
                    and to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(block_timestamp))
                            from {{ this }}
                        )
                    {% endif %}
            {% elif chain == "ethereum" %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    event_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount,
                    contract_address as token_address,
                    amount_usd
                from {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
                where not to_address in (select contract_address from distinct_contracts)
                    and not from_address in (select contract_address from distinct_contracts)
                    and to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(block_timestamp))
                            from {{ this }}
                        )
                    {% endif %}
            {% elif chain == "optimism" %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    event_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount,
                    contract_address as token_address,
                    amount_usd
                from {{ source('OPTIMISM_FLIPSIDE', 'ez_token_transfers') }}
                where not to_address in (select contract_address from distinct_contracts)
                    and not from_address in (select contract_address from distinct_contracts)
                    and to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(block_timestamp))
                            from {{ this }}
                        )
                    {% endif %}
            {% elif chain == "polygon" %}
                select
                    block_timestamp,
                    block_number,
                    tx_hash,
                    event_index as index,
                    from_address,
                    to_address,
                    amount_precise as amount,
                    contract_address as token_address,
                    amount_usd
                from {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
                where not to_address in (select contract_address from distinct_contracts)
                    and not from_address in (select contract_address from distinct_contracts)
                    and to_address != from_address
                    and lower(from_address) != lower('0x0000000000000000000000000000000000000000')
                    and lower(to_address) != lower('0x0000000000000000000000000000000000000000')
                    {% if is_incremental() %}
                        and block_timestamp >= (
                            select dateadd('day', -3, max(block_timestamp))
                            from {{ this }}
                        )
                    {% endif %}
            {% elif chain == "tron" %}
                with chain_prices as (
                    select date as date, contract_address, decimals, symbol, shifted_token_price_usd as price
                    from {{ ref("fact_coingecko_token_date_adjusted_gold") }}
                    inner join {{ ref('dim_coingecko_token_map')}}
                        on coingecko_id = coingecko_token_id
                    where
                        chain = 'tron'
                        and date < dateadd(day, -1, to_date(sysdate()))
                    union
                    select dateadd('day', -1, to_date(sysdate())) as date, contract_address, decimals, symbol, token_current_price as price
                    from {{ ref("fact_coingecko_token_realtime_data") }}
                    inner join {{ ref('dim_coingecko_token_map')}}
                        on token_id = coingecko_token_id
                    where chain = 'tron'
                    union
                    select to_date(sysdate()) as date, contract_address, decimals, symbol, token_current_price as price
                    from {{ ref("fact_coingecko_token_realtime_data") }}
                    inner join {{ ref('dim_coingecko_token_map')}}
                        on token_id = coingecko_token_id
                    where chain = 'tron'
                ),
                prices as (
                    select 
                        date,
                        contract_address,
                        max(decimals) as decimals,
                        max(symbol) as symbol,
                        max(price) as price
                    from chain_prices
                    group by date, contract_address
                )
                select
                    t.block_number,
                    t.datetime::timestampntz as block_timestamp,
                    CONCAT('0x', t.transaction_hash) as tx_hash,
                    t.transaction_index as index,
                    t.trx_from_address as from_address,
                    t.trx_to_address as to_address,
                    t.value as amount,
                    t.token_address,
                    t.value * coalesce(prices.price, 0) as amount_usd
                    -- value_usd as amount_usd
                from sonarx_tron.tron_share.token_transfers as t
                left join prices on lower(t.token_address) = lower(prices.contract_address) and to_date(datetime::timestampntz) = prices.date
                where trx_to_address != trx_from_address
                and lower(trx_to_address) not in (lower('TMerfyf1KwvKeszfVoLH3PEJH52fC2DENq'), lower('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb')) 
                and lower(trx_from_address) not in (lower('TMerfyf1KwvKeszfVoLH3PEJH52fC2DENq'), lower('T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'))
                and not lower(trx_to_address) in (select lower(contract_address) from distinct_contracts)
                and not lower(trx_from_address) in (select lower(contract_address) from distinct_contracts)
                {% if is_incremental() %}
                    and datetime::timestampntz >= (
                        select dateadd('day', -3, max(block_timestamp))
                        from {{ this }}
                    )
                {% endif %}
            {% endif %}
        )
    {% endif %}
    select distinct
        t1.block_timestamp,
        t1.block_number,
        t1.tx_hash,
        t1.index,
        t1.token_address,
        t1.from_address,
        t1.to_address,
        t1.amount,
        t1.amount_usd
    from transfers t1
    where lower(token_address) not in (select lower(contract_address) from {{ ref("fact_" ~ chain ~ "_stablecoin_contracts")}})
    {% if is_incremental() %}
        and block_timestamp >= (
            select dateadd('day', -3, max(block_timestamp))
            from {{ this }}
        )
    {% endif %}
{% endmacro %}
