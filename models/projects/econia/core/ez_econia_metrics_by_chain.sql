{{
    config(
        materialized='table',
        snowflake_warehouse='ECONIA',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with econia_tvl as (
    {{ get_defillama_protocol_tvl('econia') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'econia_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'econia' as artemis_id
    , 'aptos' as chain

    -- Standardized Metrics

    -- Usage Data
    , econia_tvl.tvl

from date_spine
left join econia_tvl using (date)
