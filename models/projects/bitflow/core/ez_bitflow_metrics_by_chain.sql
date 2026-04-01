{{
    config(
        materialized='table',
        snowflake_warehouse='BITFLOW',
        database='BITFLOW',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with bitflow_tvl as (
    {{ get_defillama_protocol_tvl('bitflow') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'bitflow_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'bitflow' as artemis_id
    , 'Defillama' as source
    , 'stacks' as chain

    -- Standardized Metrics
    , bitflow_tvl.tvl

from date_spine
left join bitflow_tvl using (date)
