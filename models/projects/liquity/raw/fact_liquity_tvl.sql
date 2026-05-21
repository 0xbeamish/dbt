{{
    config(
        materialized='table',
        snowflake_warehouse='LIQUITY',
        database='RESULTS',
        schema='EZ_METRICS_RAW',
    )
}}

with agg_tvl as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref('fact_liquity_v1_tvl'),
                ref('fact_liquity_v2_tvl')
            ]
        )
    }}
)

select * from agg_tvl