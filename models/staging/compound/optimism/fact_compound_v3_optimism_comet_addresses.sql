{{
    config(
        materialized="incremental",
        snowflake_warehouse="COMPOUND",
        unique_key="address",
        incremental_strategy="merge",
    )
}}

select
    distinct '0x' || substr(topics[1],27, 40) as address,
    to_date(sysdate()) as extraction_date
from {{ ref("fact_optimism_events") }}
where contract_address = lower('0x84E93EC6170ED630f5ebD89A1AAE72d4F63f2713') -- Optimism Configurator
    and lower(topic_zero) = lower('0x3da528dfe78562a1f409134989443b5f21ee92023a64b90dedeb2002415189b6') -- CometDeployed event
    and block_number >= 118406292
{% if is_incremental() %}
    and block_timestamp >= (select max(extraction_date) from {{ this }})
{% endif %}
