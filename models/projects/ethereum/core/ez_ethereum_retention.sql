{{ 
    config(
        materialized="table",
        snowflake_warehouse="ethereum",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("ethereum") }}