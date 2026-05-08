{{
    config(
        materialized='table',
        snowflake_warehouse='STELLASWAP',
        database='RESULTS',
        schema='EZ_METRICS_BY_DIMENSION',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with stellaswap_tvl as (
    {{ get_defillama_protocol_tvl('stellaswap') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'stellaswap_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'stellaswap' as artemis_id
    , 'Defillama' as source
    , 'moonbeam' as chain

    -- Standardized Metrics
    -- Usage Metrics
    , stellaswap_tvl.tvl

from date_spine
left join stellaswap_tvl using (date)
