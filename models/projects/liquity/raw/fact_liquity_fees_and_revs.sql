{{
    config(
        materialized='table',
        snowflake_warehouse='LIQUITY',
        database='RESULTS',
        schema='EZ_METRICS_RAW',
    )
}}
with agg_fees_and_revs as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref('fact_liquity_v1_fees_and_revs'),
                ref('fact_liquity_v2_fees_and_revs')
            ]
        )
    }}
)
select
    date,
    chain,
    token,
    revenue_native,
    revenue_usd
from agg_fees_and_revs