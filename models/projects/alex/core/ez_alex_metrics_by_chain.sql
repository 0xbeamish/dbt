{{
    config(
        materialized='table',
        snowflake_warehouse='ALEX',
        database='ALEX',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with alex_tvl as (
    {{ get_defillama_protocol_tvl('alex') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'alex_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'alex' as artemis_id
    , 'Defillama' as source
    , 'stacks' as chain

    -- Standardized Metrics
    , alex_tvl.tvl as spot_tvl
    , alex_tvl.tvl as tvl

from date_spine
left join alex_tvl using (date)
