{{
    config(
        materialized='table',
        snowflake_warehouse='LIQUIDSWAP',
        database='LIQUIDSWAP',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with liquidswap_tvl as (
    {{ get_defillama_protocol_tvl('liquidswap') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'liquidswap_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'liquidswap' as artemis_id
    , 'aptos' as chain

    -- Standardized Metrics

    -- Usage Data
    , liquidswap_tvl.tvl

from date_spine
left join liquidswap_tvl using (date)
