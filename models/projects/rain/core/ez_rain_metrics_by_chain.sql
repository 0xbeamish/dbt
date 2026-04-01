{{
    config(
        materialized="table",
        snowflake_warehouse="RAIN",
        database="rain",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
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
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'combined_volume'
    ], column_name='chain') }}
)
select
    date_spine.date,
    'rain' as app,
    'Payment' as category,
    date_spine.chain,
    combined_volume.payment_volume,
    combined_volume.payment_txns
from date_spine
left join combined_volume using (date, chain)