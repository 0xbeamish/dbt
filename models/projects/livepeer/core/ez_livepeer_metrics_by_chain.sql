{{
    config(
        materialized="table",
        snowflake_warehouse="LIVEPEER",
        database="livepeer",
        schema="core",
        alias="ez_metrics_by_chain",
    )
}}

SELECT

    date,
    chain,
    'livepeer' as artemis_id,
    fees

FROM {{ ref("fact_livepeer_revenue") }}
