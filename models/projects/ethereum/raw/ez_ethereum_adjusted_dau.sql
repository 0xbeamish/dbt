{{
    config(
        materialized="incremental",
        snowflake_warehouse="ETHEREUM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        incremental_strategy="merge",
        unique_key="date"
    )
}}

{{ get_adjusted_dau("ethereum") }}
