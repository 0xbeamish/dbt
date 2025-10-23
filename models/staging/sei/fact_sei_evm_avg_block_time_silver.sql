{{
    config(
        materialized="incremental",
        unique_key="date",
    )
}}
select
    date(a.time) as date
    , avg(datediff(second, a.time, b.time)) as evm_avg_block_time
from {{ source("sei_dune", "blocks") }} a
join {{ source("sei_dune", "blocks") }} b
  on a.number = b.number - 1
where date(a.time) < date(sysdate())
  and date(b.time) < date(sysdate())
{% if is_incremental() %}
    and a.time >= (select dateadd('day', -3, max(date)) from {{ this }})
    and b.time >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
group by 1
