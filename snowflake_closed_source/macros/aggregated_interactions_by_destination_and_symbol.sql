{% macro aggregated_interactions_by_destination_and_symbol(chain) %}

    {% set symbol = "ETH" %}

    {% if chain == "polygon" %} {% set symbol = "MATIC" %}
    {% elif chain == "bsc" %} {% set symbol = "BNB" %}
    {% elif chain == "avalanche" %} {% set symbol = "AVAX" %}
    {% endif %}

    with
        transfers as (
            {% if chain == "solana" %}
                select
                    block_timestamp,
                    tx_from as from_address,
                    tx_to as to_address,
                    mint as contract_address,
                    symbol,
                    -- For Solana this is the raw amount. It is a limitation of the
                    -- Solana data
                    amount as amount_native,
                    amount_native * price as amount_usd
                from {{ source('SOLANA_FLIPSIDE', 'fact_transfers') }}
                left join
                    {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_prices_hourly') }}
                    on date_trunc('hour', block_timestamp) = hour
                    and lower(mint) = lower(token_address)
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}
            {% elif chain == "tron" %}
                select
                    block_timestamp,
                    from_address,
                    to_address,
                    token_address as contract_address,
                    token_symbol as symbol,
                    amount as amount_native,
                    usd_amount as amount_usd
                from tron_allium.assets.trc20_token_transfers
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}

                union all

                select
                    block_timestamp,
                    from_address,
                    to_address,
                    token_address as contract_address,
                    token_symbol as symbol,
                    amount as amount_native,
                    usd_amount as amount_usd
                from tron_allium.assets.trx_token_transfers
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}
            {% elif chain == "ton" %}
                select
                    block_timestamp,
                    from_address,
                    to_address,
                    contract_address,
                    symbol,
                    amount as amount_native,
                    null as amount_usd
                from pc_dbt_db.prod.fact_ton_stablecoin_transfers
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}
            {% elif chain == "celo" %}
                select
                    block_timestamp,
                    from_address,
                    to_address,
                    contract_address,
                    null as symbol,
                    -- We dont currently support decimals for Celo tokens
                    -- We will get an overflow without setting amount_native to null
                    null as amount_native,
                    null as amount_usd
                from pc_dbt_db.prod.fact_celo_token_transfers
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}
            {% else %}
                select
                    block_timestamp,
                    from_address,
                    to_address,
                    'native' as contract_address,
                    '{{symbol}}' as symbol,
                    amount as amount_native,
                    amount_usd
                from 
                    {% if chain == 'arbitrum' %}
                        {{ source('ARBITRUM_FLIPSIDE', 'ez_native_transfers') }}
                    {% elif chain == 'avalanche' %}
                        {{ source('AVALANCHE_FLIPSIDE', 'ez_native_transfers') }}
                    {% elif chain == 'base' %}
                        {{ source('BASE_FLIPSIDE', 'ez_native_transfers') }}
                    {% elif chain == 'bsc' %}
                        {{ source('BSC_FLIPSIDE', 'ez_native_transfers') }}
                    {% elif chain == 'ethereum' %}
                        {{ source('ETHEREUM_FLIPSIDE', 'ez_native_transfers') }}
                    {% elif chain == 'optimism' %}
                        {{ source('OPTIMISM_FLIPSIDE', 'ez_native_transfers') }}
                    {% elif chain == 'polygon' %}
                        {{ source('POLYGON_FLIPSIDE', 'ez_native_transfers') }}
                    {% endif %}
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}

                union all

                select
                    block_timestamp,
                    from_address,
                    to_address,
                    contract_address,
                    symbol,
                    amount as amount_native,
                    amount_usd
                from 
                    {% if chain == 'arbitrum' %}
                        {{ source('ARBITRUM_FLIPSIDE', 'ez_token_transfers') }}
                    {% elif chain == 'avalanche' %}
                        {{ source('AVALANCHE_FLIPSIDE', 'ez_token_transfers') }}
                    {% elif chain == 'base' %}
                        {{ source('BASE_FLIPSIDE', 'ez_token_transfers') }}
                    {% elif chain == 'bsc' %}
                        {{ source('BSC_FLIPSIDE', 'ez_token_transfers') }}
                    {% elif chain == 'ethereum' %}
                        {{ source('ETHEREUM_FLIPSIDE', 'ez_token_transfers') }}
                    {% elif chain == 'optimism' %}
                        {{ source('OPTIMISM_FLIPSIDE', 'ez_token_transfers') }}
                    {% elif chain == 'polygon' %}
                        {{ source('POLYGON_FLIPSIDE', 'ez_token_transfers') }}
                    {% endif %}
                {% if is_incremental() %}
                    where
                        block_timestamp
                        > (select max(latest_interaction_timestamp) from {{ this }})
                {% endif %}
            {% endif %}
        ),
        aggregated_data as (
            select
                from_address,
                to_address,
                contract_address,
                max(symbol) as symbol,
                count(*) as num_transfers,
                sum(amount_native) as total_amount_native,
                sum(amount_usd) as total_amount,
                min(block_timestamp) as initial_interaction_timestamp,
                max(block_timestamp) as latest_interaction_timestamp
            from transfers
            group by 1, 2, 3
        )
    select
        from_address,
        to_address,
        contract_address,
        '{{ chain }}' as chain
        {% if is_incremental() %}
            ,
            coalesce(aggregated_data.symbol, t.symbol) as symbol,
            coalesce(aggregated_data.num_transfers, 0)
            + coalesce(t.num_transfers, 0) as num_transfers,
            coalesce(aggregated_data.total_amount_native, 0)
            + coalesce(t.total_amount_native, 0) as total_amount_native,
            coalesce(aggregated_data.total_amount, 0)
            + coalesce(t.total_amount, 0) as total_amount,
            coalesce(
                t.initial_interaction_timestamp,
                aggregated_data.initial_interaction_timestamp
            ) as initial_interaction_timestamp,
            coalesce(
                aggregated_data.latest_interaction_timestamp,
                t.latest_interaction_timestamp
            ) as latest_interaction_timestamp
        {% else %}
            ,
            symbol,
            num_transfers,
            total_amount_native,
            total_amount,
            initial_interaction_timestamp,
            latest_interaction_timestamp
        {% endif %}
    from aggregated_data
    {% if is_incremental() %}
        left join {{ this }} t using (from_address, to_address, contract_address)
    {% endif %}
{% endmacro %}
