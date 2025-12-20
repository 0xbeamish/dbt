{% macro distinct_contract_addresses(chain) %}
    select min(block_timestamp) as block_timestamp, to_address as contract_address, min(type) as type
    from
    {% if chain == "arbitrum" %}
        {{ source('ARBITRUM_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "avalanche" %}
        {{ source('AVALANCHE_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "base" %}
        {{ source('BASE_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "blast" %}
        {{ source('BLAST_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "bsc" %}
        {{ source('BSC_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "ethereum" %}
        {{ source('ETHEREUM_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "optimism" %}
        {{ source('OPTIMISM_FLIPSIDE', 'fact_traces') }}
    {% elif chain == "polygon" %}
        {{ source('POLYGON_FLIPSIDE', 'fact_traces') }}
    {% endif %}
    where type in ('CREATE', 'CREATE2')
        and contract_address is not null
        {% if is_incremental() %}
            and block_timestamp >= (select dateadd('day', -3, max(block_timestamp)) from {{ this }})
        {% endif %}
    group by contract_address
{% endmacro %}

