{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="RESULTS",
        schema="EZ_METRICS",
    )
}}

select * from {{ ref("fact_sec_gov_10q_pivot") }} order by metric_name
