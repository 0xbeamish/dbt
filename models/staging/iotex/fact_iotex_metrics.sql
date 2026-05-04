{# iotex chain sunset 2026-05-02 (Chris ratify msg 1707/1712). See ez_iotex_metrics.sql header. #}
{{
    config(
        enabled=false,
        materialized="incremental",
        snowflake_warehouse="IOTEX",
        unique_key="date",
    )
}}

with
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_iotex_metrics") }}
    )
select
    value:date::date as date,
    value:fees::number as fees_native,
    value:daily_active_addresses::number as dau,
    value:daily_txns::number as txns
from
    {{ source("PROD_LANDING", "raw_iotex_metrics") }},
    lateral flatten(input => parse_json(source_json))
where extraction_date = (select max_date from max_extraction)
{% if is_incremental() %}
    and date >= (select max(this.date) from {{ this }} as this)
{% endif %}