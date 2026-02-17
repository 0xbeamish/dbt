{{
    config(
        materialized="incremental",
        unique_key=["contract_address", "date"],
        snowflake_warehouse="SEI_LG",
        incremental_strategy="merge",
        enabled=false,
    )
}}

{% set backfill_date = var('backfill_date', none) %}

-- Pre-aggregate real user counts per contract per date
select
    du.contract_address,
    du.date,
    count(distinct case when ru.is_real_user then du.user_address end) as real_users
from {{ ref("fact_sei_daily_users") }} du
left join {{ ref("fact_sei_real_users") }} ru
    on du.contract_address = ru.contract_address
    and du.user_address = ru.user_address
{% if is_incremental() %}
    {% if backfill_date %}
where du.date >= date('{{ backfill_date }}')
    {% else %}
where du.date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
{% endif %}
group by du.contract_address, du.date
