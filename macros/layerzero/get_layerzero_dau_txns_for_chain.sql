{% macro get_layerzero_dau_txns_for_chain(chain) %}
    select
        date(block_timestamp) as date
        , count(distinct origin_from_address) as DAU
        , count(*) as txns
        , '{{chain}}' as chain
    from
        {% if chain == "arbitrum" %}
            {{ source('ARBITRUM_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "avalanche" %}
            {{ source('AVALANCHE_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "base" %}
            {{ source('BASE_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "blast" %}
            {{ source('BLAST_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "bsc" %}
            {{ source('BSC_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "ethereum" %}
            {{ source('ETHEREUM_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "gnosis" %}
            {{ source('GNOSIS_FLIPSIDE_OSS', 'fact_event_logs') }}
        {% elif chain == "optimism" %}
            {{ source('OPTIMISM_FLIPSIDE', 'fact_event_logs') }}
        {% elif chain == "polygon" %}
            {{ source('POLYGON_FLIPSIDE', 'fact_event_logs') }}
        {% endif %}
    where
        topics [0] in (
            '0xe8d23d927749ec8e512eb885679c2977d57068839d8cca1a85685dbbea0648f6',
            '0xe9bded5f24a4168e4f3bf44e00298c993b22376aad8c58c7dda9718a54cbea82'
        )
    {% if is_incremental() %}
        and date(block_timestamp) >= (
        select dateadd('day', -1, max(date))
        from {{ this }}
        )
    {% endif %}
    group by 1
{% endmacro %}
