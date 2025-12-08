{% macro flipside_lending_flashloan_fees(chain, protocol) %}
-- Flipside is rolling out changes to the schema for these tables. So far they have only changed Arbitrum.

    select
        block_timestamp::date as date
        , '{{chain}}' as chain
        , '{{protocol}}' as protocol
        {% if chain == 'arbitrum' %}
            , token_address as flashloan_token
        {% else %}
            , flashloan_token as token_address
        {% endif %}
        , sum(premium_amount) as amount_nominal
        , sum(coalesce(premium_amount_usd, 0)) as amount_usd
    from
    {% if chain == "arbitrum" %}
        {{ source('ARBITRUM_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    {% elif chain == "avalanche" %}
        {{ source('AVALANCHE_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    {% elif chain == "base" %}
        {{ source('BASE_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    {% elif chain == "ethereum" %}
        {{ source('ETHEREUM_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    -- {% elif chain == "gnosis" %}
    --     {{ source('GNOSIS_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    {% elif chain == "optimism" %}
        {{ source('OPTIMISM_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    {% elif chain == "polygon" %}
        {{ source('POLYGON_FLIPSIDE_DEFI', 'ez_lending_flashloans') }}
    {% endif %}
    where platform = '{{protocol}}'
    group by 1, 2, 3, 4
{% endmacro %}
