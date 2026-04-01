{{
    config(
        materialized="incremental",
        snowflake_warehouse="RAIN",
        database="rain",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}
{% set backfill_date = var("backfill_date", None) %}
{% set chains = ['arbitrum', 'base', 'ethereum', 'optimism', 'polygon'] %}
with combined_volume as (
    {% for chain in chains %}
        select
            date,
            daily_total_volume_usd as volume,
            transaction_count as txns
        from {{ ref("fact_rain_" ~ chain ~ "_transfer_volume") }}
        {% if not loop.last %}union all{% endif %}
    {% endfor %}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'combined_volume'
        ]
    ) }}
)
select
    date_spine.date,
    'rain' as app,
    'Payment' as category,
    sum(combined_volume.volume) as payment_volume,
    sum(combined_volume.txns) as payment_txns,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join combined_volume using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
group by date_spine.date
order by date_spine.date desc