{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}


{{
dbt_utils.union_relations(
    relations=[
        ref("fact_dai_eth_supply"),
        ref("fact_dai_dsr_supply"),
    ]
)
}}