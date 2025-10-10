{{
    config(
        materialized="incremental",
        unique_key=["date", "contract_address", "address"],
        snowflake_warehouse="SOLANA_4XLG_COMP_OPT",
        incremental_predicates = [
            "DBT_INTERNAL_DEST.date >= dateadd(day, -5, sysdate())"
        ]
    )
}}

-- Sample run: dbt run -s fact_solana_address_balances_forward_filled_2025_q4 --vars '{"start_date": "2025-10-01", "end_date": "2025-11-01"}'

{% set start_date = var('start_date', '') %}
{% set end_date = var('end_date', '') %}

{% set max_date = '2025-12-31' %}
{% set min_date = '2025-10-01' %}

{{ solana_address_balances_forward_filled(start_date, end_date, max_date, min_date) }}