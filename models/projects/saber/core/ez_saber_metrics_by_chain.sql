{{
    config(
        materialized='table',
        snowflake_warehouse='SABER',
        database='SABER',
        schema='core',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias='ez_metrics_by_chain'
    )
}}

with saber_tvl as (
    {{ get_defillama_protocol_tvl('saber') }}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
            'saber_tvl'
        ]
    ) }}
)

select
    date_spine.date
    , 'saber' as artemis_id
    , 'Defillama' as source
    , 'solana' as chain

    -- Usage Data
    , saber_tvl.tvl

from date_spine
left join saber_tvl using (date)
