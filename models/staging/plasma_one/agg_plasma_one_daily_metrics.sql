{{
    config(
        materialized="incremental",
        snowflake_warehouse="PLASMA",
        incremental_strategy="merge",
        unique_key=["date", "token"],
    )
}}

select
    date,
    token,
    count(distinct from_address) as daa,
    count(*) as txn_count,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_plasma_one_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, token
