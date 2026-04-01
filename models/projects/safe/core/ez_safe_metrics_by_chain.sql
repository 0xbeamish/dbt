{{
    config(
        materialized="table",
        database = 'SAFE',
        schema = 'core',
        snowflake_warehouse = 'SAFE',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}

with tvl as (
    select
        date
        , chain
        , tvl
    from {{ ref("fact_safe_tvl_by_chain") }}
)
, safes_created as (
    select
        date
        , chain
        , safes_created
    from {{ ref("fact_safe_daily_safes_created") }}
)
, date_spine as (
    {{
        custom_date_spine(
            ctes_list=[
                'tvl',
                'safes_created'
            ]
            , column_name='chain'
        )
    }}
)

select
    ds.date
    , ds.chain
    , safes_created as multisigs_created
    , tvl as value_in_multisigs
from date_spine ds
left join tvl using (date, chain)
left join safes_created using (date, chain)
