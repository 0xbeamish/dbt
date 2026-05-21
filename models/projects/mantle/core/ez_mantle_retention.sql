{{ 
    config(
        materialized="table",
        snowflake_warehouse="mantle",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("mantle") }}