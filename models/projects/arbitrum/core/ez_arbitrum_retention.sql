{{ 
    config(
        materialized="table",
        snowflake_warehouse="arbitrum",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("arbitrum") }}