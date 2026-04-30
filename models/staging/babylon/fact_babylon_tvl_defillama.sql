{{ config(materialized="incremental", snowflake_warehouse='BABYLON') }}

with tvl as (
    select
        *
    from
        {{ref('fact_defillama_protocol_tvls')}}
    where
        try_cast(defillama_protocol_id as int) = 5258
)
select
    date,
    tvl
from tvl
{% if not is_incremental() %}
    where date < '2025-05-01'
{% endif %}
{% if is_incremental() %}
    where date > (select max(date) from {{ this }})
{% endif %}
