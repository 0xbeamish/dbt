{{ 
    config(
        materialized="table",
        snowflake_warehouse="polygon",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("polygon") }}