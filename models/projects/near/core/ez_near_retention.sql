{{ 
    config(
        materialized="table",
        snowflake_warehouse="near",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("near") }}