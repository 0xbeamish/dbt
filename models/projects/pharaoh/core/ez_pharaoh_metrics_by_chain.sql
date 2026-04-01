{{
    config(
        materialized='table',
        snowflake_warehouse='PHARAOH',
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with pharaoh_tvl as (
    {{ get_defillama_protocol_tvl('pharaoh') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'pharaoh_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'pharaoh' as artemis_id
    , 'Defillama' as source
    , 'avalanche' as chain

    -- Usage Data
    , pharaoh_tvl.tvl

from date_spine
left join pharaoh_tvl using (date)
