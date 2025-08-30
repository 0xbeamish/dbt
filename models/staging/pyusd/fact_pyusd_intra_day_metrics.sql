{{ config(materialized='table', snowflake_warehouse='PYUSD') }}

{% set chains = ['ethereum', 'solana', 'arbitrum'] %}


with
    dates AS (
        {% for chain in chains %}
        select date, '{{ chain }}' as chain
        from {{ref('dim_date_spine')}}
        where date >= (
            select min(date) 
            from {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }} 
            where symbol = 'PYUSD'
        )
            and date <= to_date(sysdate())
        {% if not loop.last %}union all{% endif %}
        {% endfor %}
    )
    , pyusd_transfers as (
        {% for chain in chains %}
            select 
                block_timestamp
                , date
                , '{{ chain }}' as chain
                , is_mint
                , is_burn
                , amount
                , transfer_volume
                , inflow
            from {{ ref("fact_" ~ chain ~ "_stablecoin_transfers") }}
            where symbol = 'PYUSD'
            {% if not loop.last %}union all{% endif %}
        {% endfor %}
    )
    , group_by_chain as (
        select 
            date
            , chain
            , sum(transfer_volume) as transfer_volume
            , sum(inflow) as inflow
        from pyusd_transfers
        group by 1, 2
    )
    , metrics as (
            select 
                dates.date
                , dates.chain
                , coalesce(group_by_chain.transfer_volume, 0) as stablecoin_transfer_volume
                , coalesce(group_by_chain.inflow, 0) as inflow
            from dates
            left join group_by_chain 
                on dates.date = group_by_chain.date
            and dates.chain = group_by_chain.chain
    )
    
select
    date
    , chain
    , stablecoin_transfer_volume
    , sum(inflow) over (partition by chain order by date) as stablecoin_total_supply
from metrics