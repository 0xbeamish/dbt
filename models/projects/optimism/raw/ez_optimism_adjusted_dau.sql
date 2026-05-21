{{
    config(
        materialized="incremental",
        snowflake_warehouse="OPTIMISM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        incremental_strategy="merge",
        unique_key="date"
    )
}}

{{ get_adjusted_dau("optimism") }}
