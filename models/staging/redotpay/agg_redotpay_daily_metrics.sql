{{
    config(
        materialized="incremental",
        snowflake_warehouse="REDOTPAY",
        incremental_strategy="merge",
        unique_key=["date", "chain", "token"],
    )
}}

select
    date,
    chain,
    token,
    count(distinct from_address) as daa,
    count(*) as txn_count,
    sum(transfer_volume) as transfer_volume
from {{ ref("fact_redotpay_transfers") }}
{% if is_incremental() %}
where date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by date, chain, token
