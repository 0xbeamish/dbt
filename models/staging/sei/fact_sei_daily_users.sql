{{
    config(
        materialized="incremental",
        unique_key=["contract_address", "date", "user_address"],
        snowflake_warehouse="SEI_LG",
        incremental_strategy="merge",
        enabled=false,
    )
}}

{% set backfill_date = var('backfill_date', none) %}

-- Simple: track which users transacted on which days
select distinct
    contract_address,
    raw_date::date as date,
    coalesce(account_abstraction_sca, from_address) as user_address
from {{ ref("fact_sei_transactions_v2") }}
where
    raw_date < to_date(sysdate())
    {% if is_incremental() %}
        {% if backfill_date %}
            and raw_date >= date('{{ backfill_date }}')
        {% else %}
            and raw_date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% endif %}
    {% endif %}
