{{
    config(
        materialized="table",
        snowflake_warehouse="COMPOUND",
        unique_key="address",
    )
}}

select 
    distinct '0x' || substr(topics[1],27, 40) as address,
    to_date(sysdate()) as extraction_date
from {{ ref("fact_base_events") }}
where contract_address = lower('0x45939657d1CA34A8FA39A924B71D28Fe8431e581') -- Base Configurator
    and lower(topic_zero) = lower('0x3da528dfe78562a1f409134989443b5f21ee92023a64b90dedeb2002415189b6') -- CometDeployed event
and block_number >= 2197594
AND TRUE
{% if is_incremental() %}
    and block_timestamp >= (select max(extraction_date) from {{ this }})
{% endif %}