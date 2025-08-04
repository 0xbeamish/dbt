{{
    config(
        materialized="table",
        snowflake_warehouse="MANTLE",
    )
}}

with contract_addresses as (
    select lower(address) as contract_address from (
        values 
            ('0x94FEC56BBEcEaCC71c9e61623ACE9F8e1B1cf473')    -- Mantle Treasury L2
            , ('0xcD9Dab9Fa5B55EE4569EdC402d3206123B1285F4')  -- Mantle Treasury L2 - FF
            , ('0x87C62C3F9BDFc09200bCF1cbb36F233A65CeF3e6')  -- Mantle Treasury L2 - RB
            , ('0x992b65556d330219e7e75C43273535847fEee262')  -- Mantle Treasury L2 - LP
    ) as t(address)
)
, deposits_token_transfers as (
    select
        date_trunc('day', block_timestamp) as date,
        lower(to_address) as contract_address,
        sum(amount_native) as amount
    from {{ ref('fact_mantle_token_transfers') }}
    where lower(contract_address) = lower('0xDeadDeAddeAddEAddeadDEaDDEAdDeaDDeAD0000')
      and lower(to_address) in (select contract_address from contract_addresses)
    group by 1, 2
)
, deposits_transactions as (
    select
        date_trunc('day', block_timestamp) as date,
        lower(contract_address) as contract_address,
        sum(decoded_log:value::float / 1e18) as amount
    from pc_dbt_db.prod.fact_mantle_decoded_events
    where lower(contract_address) in (select contract_address from contract_addresses)
      and event_name = 'SafeReceived'
      and lower(decoded_log:sender::string) in (
            lower('0x3dc5fcb0ad5835c6059112e51a75b57dba668eb8')
            , lower('0x87c185befffb36a42b741d10601a007e997a63ba')  -- Mantle Treasury L2 - RB
            , lower('0x94fec56bbeceacc71c9e61623ace9f8e1b1cf473')  -- Mantle Treasury L2
            , lower('0x6cba077d58fa613b793168c705d1a656ba4f50e3')  -- Mantle Treasury L2 - FF
            , lower('0xcc401649651a98ad9aede0146b89fa567c98bbb3')
            , lower('0xa6b12425f236ee85c6e0e60df9c422c9e603cf80')
      )
    group by 1, 2

)

, deposits as (
    select * from deposits_token_transfers
    union all
    select * from deposits_transactions
)

, withdrawals as (
    select
        date_trunc('day', block_timestamp) as date,
        lower(contract_address) as contract_address,
        sum(try_to_double(decoded_log:value::string) / 1e18) as amount
    from pc_dbt_db.prod.fact_mantle_decoded_events
    where decoded_log:sender::string is null
      and (
        lower(contract_address) = lower('0x94fec56bbeceacc71c9e61623ace9f8e1b1cf473')
        or ( 
          lower(contract_address) in (select contract_address from contract_addresses)
          and lower(decoded_log:to::string) not in (select contract_address from contract_addresses)
          and lower(contract_address) != lower('0x94fec56bbeceacc71c9e61623ace9f8e1b1cf473')
        )
        and decoded_log:value:float > 0
        and decoded_log:value::string not ilike '0x%'
        and regexp_like(decoded_log:value::string, '^[0-9]+$')
      )
    group by 1, 2
)

, daily_net_flows as (
    select
        coalesce(d.date, w.date) as date,
        coalesce(d.contract_address, w.contract_address) as contract_address,
        coalesce(d.amount, 0) as deposit,
        coalesce(w.amount, 0) as withdrawal,
        coalesce(d.amount, 0) - coalesce(w.amount, 0) as net_flow
    from deposits d
    full outer join withdrawals w
        on d.date = w.date and d.contract_address = w.contract_address
)

, dates as (
    select date
    from pc_dbt_db.prod.dim_date_spine
    where date < to_date(sysdate()) and date >= (select min(date) from daily_net_flows)
)

, all_dates_per_contract as (
    select
        ds.date,
        ca.contract_address
    from dates ds
    cross join contract_addresses ca
)

, joined_flows as (
    select
        ad.date,
        ad.contract_address,
        coalesce(dnf.net_flow, 0) as net_flow
    from all_dates_per_contract ad
    left join daily_net_flows dnf
        on ad.date = dnf.date and ad.contract_address = dnf.contract_address
)

, forward_filled_with_balance as (
    select
        date,
        contract_address,
        net_flow_filled,
        coalesce(
            last_value(cumulative_net_flow ignore nulls) over (
                partition by contract_address order by date
                rows between unbounded preceding and current row
            ),
            0
        ) as balance
    from (
        select
            date,
            contract_address,
            coalesce(
                last_value(net_flow ignore nulls) over (
                    partition by contract_address order by date
                    rows between unbounded preceding and current row
                ),
                0
            ) as net_flow_filled,
            sum(net_flow) over (
                partition by contract_address order by date
                rows between unbounded preceding and current row
            ) as cumulative_net_flow
        from joined_flows
    ) t
)
select
    date
    , contract_address
    , net_flow_filled
    , balance
from forward_filled_with_balance
order by date desc
