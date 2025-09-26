{% macro get_stablecoin_fees(chain) %}
    select
        date
        , stablecoin_fees
        , stablecoin_fees_native
        
        , avg_stablecoin_fees
        , avg_stablecoin_fees_native

        , median_stablecoin_fees
        , median_stablecoin_fees_native
    from {{ref("fact_" ~ chain ~ "_stablecoin_fees")}}
{% endmacro %}