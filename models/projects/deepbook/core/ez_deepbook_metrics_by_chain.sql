{{
    config(
        materialized='table',
        snowflake_warehouse='DEEPBOOK',
        database='DEEPBOOK',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with deepbook_tvl as (
    {{ get_defillama_protocol_tvl('deepbook') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'deepbook_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'deepbook' as artemis_id
    , 'sui' as chain

    -- Standardized Metrics
    , deepbook_tvl.tvl

from date_spine
left join deepbook_tvl using (date)
