
{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="BITTENSOR"
    )
}}


{% set backfill_date = var("backfill_date", None) %}

SELECT
    date_spine.date
    , 
FROM date_spine
LEFT JOIN tao_txns
    ON date_spine.date = tao_txns.date
