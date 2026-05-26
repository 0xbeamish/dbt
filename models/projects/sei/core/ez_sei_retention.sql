{{
    config(
        materialized="table",
        snowflake_warehouse="SEI_LG",
        database="RESULTS",
        schema="EZ_METRICS",
    )
 }}

{{ get_cohort_retention("sei") }}