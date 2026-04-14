{% macro geo_labels(include_address_propagation="TRUE", chains=none) %}
    with
        exchange_labels as (
            select address, chain, country, subregion, region
            from {{ ref("dim_exchange_model") }}
        ),
        -- Timezone labels are null for country and subregion
        timezone_labels as (
            select address, chain, country, subregion, region
            from {{ ref("dim_geo_timezone_model") }}
        ),
        ip_labels as (
            select address, chain, country, subregion, region
            from {{ ref("dim_quicknode_model") }}
        )
        {% if include_address_propagation == "TRUE" %}
            ,
            address_propagation as (
                select address, chain, country, subregion, region
                from {{ ref("dim_address_propagation_model") }}
            )
        {% endif %}

    select
        address,
        chain
        {% if include_address_propagation == "TRUE" %}
            ,
            case
                when exchange_labels.address is not null
                then exchange_labels.country
                when ip_labels.address is not null
                then ip_labels.country
                when
                    address_propagation.address is not null
                    and address_propagation.country is not null
                then address_propagation.country
                else timezone_labels.country
            end as country,
            case
                when exchange_labels.address is not null
                then exchange_labels.subregion
                when ip_labels.address is not null
                then ip_labels.subregion
                when
                    address_propagation.address is not null
                    and address_propagation.country is not null
                then address_propagation.subregion
                else timezone_labels.subregion
            end as subregion,
            case
                when exchange_labels.address is not null
                then exchange_labels.region
                when ip_labels.address is not null
                then ip_labels.region
                when
                    address_propagation.address is not null
                    and address_propagation.country is not null
                then address_propagation.region
                when timezone_labels.address is not null
                then timezone_labels.region
                else address_propagation.region
            end as region,
            case
                when exchange_labels.address is not null
                then 'exchange-labels'
                when ip_labels.address is not null
                then 'ip-labels'
                when
                    address_propagation.address is not null
                    and address_propagation.country is not null
                then 'address-propagation'
                when timezone_labels.address is not null
                then 'timezone-labels'
                else 'address-propagation'
            end as source
        {% else %}
            ,
            coalesce(
                exchange_labels.country, ip_labels.country, timezone_labels.country
            ) as country,
            coalesce(
                exchange_labels.subregion,
                ip_labels.subregion,
                timezone_labels.subregion
            ) as subregion,
            coalesce(
                exchange_labels.region, ip_labels.region, timezone_labels.region
            ) as region,
            case
                when exchange_labels.address is not null
                then 'exchange-labels'
                when ip_labels.address is not null
                then 'ip-labels'
                else 'timezone-labels'
            end as source
        {% endif %}
        , sysdate() as last_updated
    from exchange_labels
    full join timezone_labels using (address, chain)
    full join ip_labels using (address, chain)
    {% if include_address_propagation == "TRUE" %}
        full join address_propagation using (address, chain)
    {% endif %}
    {% if chains is not none %}
        where chain in ('{{ chains | join("', '") }}')
    {% endif %}
{% endmacro %}
