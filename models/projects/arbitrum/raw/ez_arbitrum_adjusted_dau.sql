{{
    config(
        materialized="incremental",
        snowflake_warehouse="ARBITRUM",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
        incremental_strategy="merge",
        unique_key="date"
    )
}}

{{ get_adjusted_dau("arbitrum") }}
