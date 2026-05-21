{% macro evm_address_propagation(chain_param) %}
    -- EDGE Case: the address can come up as a different country across all the chains
    -- depending on the exchanges it interacted with
    {% set evm_chains = [
        "arbitrum",
        "avalanche",
        "base",
        "bsc",
        "ethereum",
        "polygon",
        "optimism",
        "celo",
    ] %}
    {% set chain_param = chain_param.lower() %}
    {% if chain_param in evm_chains %}
        {% do evm_chains.remove(chain_param) %}
        {% do log("Removed chain from evm_chains: " ~ chain_param) %}
    {% else %} {% do log("Chain not found in list of chains: " ~ chain_param) %}
    {% endif %}

    with
        geo_tagged_evm_addresses as (
            {{ geo_labels(include_address_propagation="FALSE", chains=evm_chains) }}
        ),
        country_tags as (
            select address, country, subregion, region, count(*) as frequency
            from geo_tagged_evm_addresses
            where country is not null
            group by 1, 2, 3, 4
        ),
        distinct_country_tags as (
            select address, country, subregion, region
            from
                (
                    select
                        address,
                        country,
                        subregion,
                        region,
                        row_number() over (
                            partition by address order by frequency desc, country
                        ) as rn
                    from country_tags
                )
            where rn = 1
        ),
        region_tags as (
            select address, country, subregion, region, count(*) as frequency
            from geo_tagged_evm_addresses
            where
                country is null
                and subregion is null
                and lower(address) not in (select lower(address) from country_tags)
            group by 1, 2, 3, 4
        ),
        distinct_region_tags as (
            select address, country, subregion, region
            from
                (
                    select
                        address,
                        country,
                        subregion,
                        region,
                        row_number() over (
                            partition by address order by frequency desc, region
                        ) as rn
                    from region_tags
                )
            where rn = 1
        ),
        count_tags as (
            select address, country, subregion, region
            from distinct_country_tags
            union all
            select address, country, subregion, region
            from distinct_region_tags
        )

    select address, '{{chain_param}}' as chain, country, subregion, region
    from count_tags
    where
        lower(address) not in (
            select lower(address)
            from {{ ref("dim_exchange_model") }}
            where chain = '{{chain_param}}'
        )
        and lower(address) not in (
            select lower(address)
            from {{ ref("dim_geo_timezone_model") }}
            where chain = '{{chain_param}}'
        )
        and lower(address) not in (
            select lower(contract_address)
            {% if chain_param == "ethereum" %}
                from {{ source(chain_param.upper(), "dim_ethereum_contract_addresses") }}
            {% else %}
                from {{ source("PROD", "dim_" ~ chain_param ~ "_contract_addresses") }}
            {% endif %}
        )
{% endmacro %}
