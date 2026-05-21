{{ 
    config(
        materialized="table",
        snowflake_warehouse="avalanche",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("avalanche") }}