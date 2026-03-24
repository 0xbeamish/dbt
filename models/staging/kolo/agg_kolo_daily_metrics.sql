{{
    config(
        materialized="incremental",
        snowflake_warehouse="KOLO",
        incremental_strategy="merge",
        unique_key=["date", "chain", "token"],
    )
}}

select
    date,
    chain,
    token,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_kolo_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, chain, token
