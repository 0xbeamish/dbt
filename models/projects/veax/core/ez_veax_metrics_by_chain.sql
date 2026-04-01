{{
    config(
        materialized='table',
        snowflake_warehouse='VEAX',
        database='VEAX',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with veax_tvl as (
    {{ get_defillama_protocol_tvl('veax') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'veax_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'veax' as artemis_id
    , 'near' as chain

    -- Standardized Metrics

    -- Usage Data
    , veax_tvl.tvl as tvl

from date_spine
left join veax_tvl using (date)
