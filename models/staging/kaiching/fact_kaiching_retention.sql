{{   
    config(
        materialized="incremental",
        snowflake_warehouse="KAICHING"
    ) 
}}

{{get_cohort_retention_for_application("kaiching", "near")}}
