{{ 
    config(
        materialized="table",
        snowflake_warehouse="optimism",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("optimism") }}