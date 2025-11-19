
{{ config(
    materialized="table",
    snowflake_warehouse="KINETIQ"
) }}

with manager_addresses as (
    select
        lower(manager_address) as manager_address,
        manager_label,
        takes_fee
    from values
        ('0x393D0B87Ed38fc779FD9611144aE649BA6082109', 'kHYPE manager', true),
        ('0xaD492f9CADcccE9c3c213edd8aE55c152cD3A3ad', 'hiHYPE manager', false),
        ('0xfdd35c5179E8594E237031dd945E0584Af29572b', 'flowHYPE manager', false),
        ('0x0c5d890Cf52973aE4A7b10fA7EE18e146d13D87B', 'asxnHYPE manager', false),
        ('0x09B4cdA849037D1717e91D201EE416bf1c113895', 'hylqHYPE manager', false),
        ('0x6e721A9D83199f95d57aFF0aF702afCcd63cd4e3', 'imcHYPE manager', false)
        as t(manager_address, manager_label, takes_fee)
),
raw_events as (
    select
        block_timestamp::date as event_date,
        lower(contract_address) as contract_address,
        topic_zero,
        coalesce(pc_dbt_db.prod.hex_to_int(substr(data, 3, 64))::numeric, 0) / 1e18 as token_amount
    from {{ ref('fact_hyperevm_events') }}
    where lower(contract_address) in (select manager_address from manager_addresses)
      and topic_zero in (
          '0xf40353ee0e00d004d05af85c621cb17f88485d244663a0b100a14c765a3e86f7', -- stake
          '0x7a099160986916546b56e28a205ffd6c46adbedd273beac728fc0e6faf2dfb4c'  -- withdraw
      )
),
classified_events as (
    select
        r.event_date,
        r.contract_address as manager_address,
        m.manager_label,
        case
            when r.topic_zero = '0xf40353ee0e00d004d05af85c621cb17f88485d244663a0b100a14c765a3e86f7'
                then 'stake'
            when r.topic_zero = '0x7a099160986916546b56e28a205ffd6c46adbedd273beac728fc0e6faf2dfb4c'
                then 'withdraw'
        end as flow_type,
        r.token_amount,
        m.takes_fee as is_fee_base_manager
    from raw_events r
    left join manager_addresses m
        on r.contract_address = m.manager_address
),
aggregated_events as (
    select
        event_date,
        manager_address,
        manager_label,
        flow_type,
        is_fee_base_manager,
        sum(token_amount) as flow_tokens
    from classified_events
    group by 1, 2, 3, 4, 5
)

select
    event_date,
    manager_address,
    manager_label,
    flow_type,
    flow_tokens,
    is_fee_base_manager
from aggregated_events
where flow_tokens <> 0
