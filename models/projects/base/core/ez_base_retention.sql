{{ 
    config(
        materialized="table",
        snowflake_warehouse="base",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("base") }}