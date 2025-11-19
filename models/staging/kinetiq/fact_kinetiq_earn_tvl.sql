{{ config(
    materialized="table",
    snowflake_warehouse="KINETIQ"
) }}

with vk_hype_transfers as (
    select
        block_timestamp::date as event_date,
        lower(contract_address) as contract_address,
        lower('0x' || substr(topics[1], 27, 40)) as from_address,
        lower('0x' || substr(topics[2], 27, 40)) as to_address,
        coalesce(pc_dbt_db.prod.hex_to_int(substr(data, 3, 64))::numeric, 0) / 1e18 as token_amount
    from (
        select
            block_timestamp,
            contract_address,
            topics,
            data,
            row_number() over (
                partition by transaction_hash, event_index
                order by block_timestamp desc
            ) as rn
        from {{ ref('fact_hyperevm_events') }}
        where lower(contract_address) = '0x9ba2edc44e0a4632eb4723e81d4142353e1bb160'
          and topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
    )
    where rn = 1
),
classified_transfers as (
    select
        event_date,
        contract_address,
        case
            when from_address = lower('0x0000000000000000000000000000000000000000') then 'mint'
            when to_address   = lower('0x0000000000000000000000000000000000000000') then 'burn'
            else null
        end as flow_type,
        token_amount
    from vk_hype_transfers
    where from_address = lower('0x0000000000000000000000000000000000000000')
       or to_address   = lower('0x0000000000000000000000000000000000000000')
),
aggregated_flows as (
    select
        event_date,
        contract_address,
        flow_type,
        sum(token_amount) as flow_tokens
    from classified_transfers
    group by 1, 2, 3
),
unioned_flows as (
    select
        event_date,
        contract_address,
        flow_type,
        case
            when flow_type = 'burn' then -flow_tokens
            else flow_tokens
        end as signed_flow_tokens
    from aggregated_flows
),
daily_supply as (
    select
        event_date,
        contract_address,
        flow_type,
        sum(signed_flow_tokens) over (
            partition by contract_address
            order by event_date, flow_type
            rows between unbounded preceding and current row
        ) as running_supply_tokens
    from unioned_flows
),
final as (
    select
        af.event_date,
        af.contract_address,
        af.flow_type,
        af.flow_tokens,
        ds.running_supply_tokens
    from aggregated_flows af
    left join daily_supply ds
        on af.event_date = ds.event_date
       and af.contract_address = ds.contract_address
       and af.flow_type = ds.flow_type
)
select
    event_date,
    contract_address,
    flow_type,
    flow_tokens,
    running_supply_tokens
from final
order by event_date, flow_type