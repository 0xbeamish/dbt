{{
    config(
        materialized="incremental",
        unique_key=["date", "contract_address", "address"],
        snowflake_warehouse="SOLANA_4XLG_COMP_OPT"
    )
}}

{% set start_date = var('start_date', '') %}
{% set end_date = var('end_date', '') %}

{% set max_date = '2025-06-30' %}
{% set min_date = '2025-04-01' %}
{% set table_date_range = '2025_q2' %}

-- Sample run: dbt run -s fact_solana_address_balances_with_labels_2025_q2 --vars '{"start_date": "2025-04-01", "end_date": "2025-05-01"}'

{{ solana_address_balances_with_labels(start_date, end_date, max_date, min_date, table_date_range) }}
