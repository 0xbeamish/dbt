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
    from {{chain}}_flipside.defi.ez_lending_flashloans 
    where platform = '{{protocol}}'
    group by 1, 2, 3, 4
{% endmacro %}