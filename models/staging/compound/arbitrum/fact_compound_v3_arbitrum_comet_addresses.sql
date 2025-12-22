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
from {{ ref("fact_arbitrum_events") }}
where contract_address = lower('0xb21b06D71c75973babdE35b49fFDAc3F82Ad3775') -- Arbitrum Configurator
    and lower(topic_zero) = lower('0x3da528dfe78562a1f409134989443b5f21ee92023a64b90dedeb2002415189b6') -- CometDeployed event
and block_number >= 87335242
AND TRUE
{% if is_incremental() %}
    and block_timestamp >= (select max(extraction_date) from {{ this }})
{% endif %}