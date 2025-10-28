{{
    config(
        materialized="table",
        snowflake_warehouse="RAIN",
        database="rain",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ez_metrics"],
    )
}}
{% set chains = ['arbitrum', 'base', 'ethereum', 'optimism', 'polygon'] %}
with combined_volume as (
    {% for chain in chains %}
        select 
            date,
            '{{ chain }}' as chain,
            daily_total_volume_usd as payment_volume,
            transaction_count as payment_txns
        from {{ ref("fact_rain_" ~ chain ~ "_transfer_volume") }}
        {% if not loop.last %}union all{% endif %}
    {% endfor %}
)
select
    date,
    'rain' as app,
    'Payment' as category,
    chain,
    payment_volume,
    payment_txns
from combined_volume
where date < to_date(sysdate())