{% macro labeled_flipside_contracts(chain, token_type_identifier) %}

with
    chain_labels as (
        select
            address,
            blockchain as chain,
            address_name as name,
            lower(
                trim(
                    replace(
                        replace(regexp_replace(
                            {% if chain == 'ethereum' %}
                                label, 
                            {% else %}
                                project_name,
                            {% endif %}
                            '[^\x00-\x7F]', ''), ' ', '_'
                        ),
                        '-',
                        '_'
                    ),
                    '_'
                )
            ) as namespace,
            case
                when label_type = 'cex'
                then 'CeFi'
                when label_type = 'dex'
                then 'DeFi'
                when label_type = 'games'
                then 'Gaming'
                when label_type = 'token'
                then 'Token'
                when label_type = 'defi'
                then 'DeFi'
                when label_type = 'layer2'
                then 'Layer 2'
                when label_type = 'nft'
                then 'NFT'
                when label_type = 'bridge'
                then 'Bridge'
                else null
            end as category,
            label_subtype as sub_category,
            modified_timestamp as last_updated
        from 
        {% if chain == "arbitrum" %}
            {{ source('ARBITRUM_FLIPSIDE', 'dim_labels') }}
        {% elif chain == "avalanche" %}
            {{ source('AVALANCHE_FLIPSIDE', 'dim_labels') }}
        {% elif chain == "base" %}
            {{ source('BASE_FLIPSIDE', 'dim_labels') }}
        {% elif chain == "bsc" %}
            {{ source('BSC_FLIPSIDE', 'dim_labels') }}
        {% elif chain == "ethereum" %}
            {{ source('ETHEREUM_FLIPSIDE', 'dim_labels') }}
        {% elif chain == "optimism" %}
            {{ source('OPTIMISM_FLIPSIDE', 'dim_labels') }}
        {% elif chain == "polygon" %}
            {{ source('POLYGON_FLIPSIDE', 'dim_labels') }}
        {% endif %}
    ),
    manual_filter as (
        select
            address,
            chain,
            name,
            namespace,
            case
                when namespace = 'wormhole' then 'Bridge' else category
            end as category,
            sub_category,
            last_updated
        from chain_labels
        where namespace is not null and namespace <> ''
    ),
    token_filter as (
        select
            address
            , '{{ chain }}' as chain
            , name
            , namespace
            , category
            , null as sub_category,
            last_updated
        from {{ ref( token_type_identifier ~ "_token_type")}}
        union 
        select
            address
            , chain
            , name
            , namespace
            , category
            , sub_category
            , last_updated
        from manual_filter
        where address not in (select address from {{ ref( token_type_identifier ~ "_token_type")}})
    )
select address, chain, name, namespace, category, sub_category, last_updated
from token_filter

{% endmacro %}
