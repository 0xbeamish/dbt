{% macro ez_rwa_by_chain(issuer_id) %}
    with date_chain_spine as (
        select 
            date, 
            chain
        from {{ ref("dim_date_spine") }}
        cross join (select distinct chain from {{ ref("agg_rwa_by_product_and_chain") }} where issuer_id = '{{ issuer_id }}')
        where date >= (select min(date) from {{ ref("agg_rwa_by_product_and_chain") }} where issuer_id = '{{ issuer_id }}')
        and date < to_date(sysdate())
    )
    select
        dcs.date
        , dcs.chain
        , agg_rwa.issuer_friendly_name
        , avg(agg_rwa.price) as price
        , sum(agg_rwa.rwa_supply_native) as tokenized_supply
        , sum(agg_rwa.net_rwa_supply_native_change) as tokenized_supply_change

        -- Standardized Metrics
        , sum(agg_rwa.rwa_supply_usd) as tokenized_market_cap
        , sum(agg_rwa.net_rwa_supply_usd_change) as tokenized_market_cap_net_change
        , sum(agg_rwa.rwa_supply_native) as tokenized_market_cap_native
        , sum(agg_rwa.net_rwa_supply_native_change) as tokenized_market_cap_native_net_change
    from date_chain_spine dcs 
    left join {{ ref( "agg_rwa_by_product_and_chain") }} agg_rwa on dcs.date = agg_rwa.date and dcs.chain = agg_rwa.chain and issuer_id = '{{ issuer_id }}'
    group by 1, 2, 3
{% endmacro %}
