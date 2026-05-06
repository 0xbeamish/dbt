{{
    config(
        materialized='table',
        snowflake_warehouse='CELLANA',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with cellana_tvl as (
    {{ get_defillama_protocol_tvl('cellana') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'cellana_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'cellana' as artemis_id
    , 'Defillama' as source
    , 'aptos' as chain

    -- Standardized Metrics

    -- Usage Data
    , cellana_tvl.tvl as tvl

from date_spine
left join cellana_tvl using (date)
