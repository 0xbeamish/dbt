{{ 
    config(
        materialized="table",
        snowflake_warehouse="tron",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("tron") }}