{{ 
    config(
        materialized="table",
        snowflake_warehouse="bsc",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("bsc") }}