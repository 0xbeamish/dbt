{% macro ez_rwa_by_product(issuer_id) %}
    with date_spine as (
        select 
            date
        from {{ ref("dim_date_spine") }}
        where date >= (select min(date) from {{ ref("agg_rwa_by_product_and_chain") }} where issuer_id = '{{ issuer_id }}')
        and date < to_date(sysdate())
    )
    select
        ds.date
        , agg_rwa.chain
        , agg_rwa.symbol
        , agg_rwa.issuer_friendly_name
        , avg(agg_rwa.price) as price
        , sum(agg_rwa.rwa_supply_usd) as tokenized_market_cap
        , sum(agg_rwa.net_rwa_supply_usd_change) as tokenized_market_cap_net_change
        , sum(agg_rwa.rwa_supply_native) as tokenized_supply
        , sum(agg_rwa.net_rwa_supply_native_change) as tokenized_supply_change
    from date_spine ds
    left join {{ ref( "agg_rwa_by_product_and_chain") }} agg_rwa on ds.date = agg_rwa.date and issuer_id = '{{ issuer_id }}'
    group by 1, 2, 3, 4
{% endmacro %}
