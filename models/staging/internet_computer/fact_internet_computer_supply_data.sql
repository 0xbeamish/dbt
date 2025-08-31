{{
    config(
        materialized="table",
        snowflake_warehouse="internet_computer"
    )
}}

with manual_vesting_data as (
    select
        date
        , dfinity_foundation
        , team_members
        , early_contributors
        , internet_computer_assoication
        , advisors_third_party_holders
        , strategic_partnerships
        , community_and_developer_grants
        , node_operators
        , private_sale
        , strategic_round
        , pre_sale_fundraising_donors
        , community_airdrop
        , dfinity_foundation + internet_computer_assoication + community_and_developer_grants + strategic_partnerships as total_protocol_holdings
        , circulating_supply as current_supply
        , total_supply
    from {{ source("MANUAL_STATIC_TABLES", "internet_computer_daily_supply_data") }}
    )
    , date_spine as (
        select
            date
        from PC_DBT_DB.PROD.dim_date_spine
        where date between (select min(date) from manual_vesting_data) and to_date(sysdate())
    )
    , forward_filled_supply_data as (
        select
            date
            , last_value(team_members ignore nulls) over (order by date rows between unbounded preceding and current row) as team_members
            , last_value(early_contributors ignore nulls) over (order by date rows between unbounded preceding and current row) as early_contributors
            , last_value(internet_computer_assoication ignore nulls) over (order by date rows between unbounded preceding and current row) as internet_computer_assoication
            , last_value(advisors_third_party_holders ignore nulls) over (order by date rows between unbounded preceding and current row) as advisors_third_party_holders
            , last_value(strategic_partnerships ignore nulls) over (order by date rows between unbounded preceding and current row) as strategic_partnerships
            , last_value(community_and_developer_grants ignore nulls) over (order by date rows between unbounded preceding and current row) as community_and_developer_grants
            , last_value(node_operators ignore nulls) over (order by date rows between unbounded preceding and current row) as node_operators
            , last_value(private_sale ignore nulls) over (order by date rows between unbounded preceding and current row) as private_sale
            , last_value(strategic_round ignore nulls) over (order by date rows between unbounded preceding and current row) as strategic_round
            , last_value(pre_sale_fundraising_donors ignore nulls) over (order by date rows between unbounded preceding and current row) as pre_sale_fundraising_donors
            , last_value(community_airdrop ignore nulls) over (order by date rows between unbounded preceding and current row) as community_airdrop
            , total_protocol_holdings
            , last_value(current_supply ignore nulls) over (order by date rows between unbounded preceding and current row) as current_supply
            , last_value(total_supply ignore nulls) over (order by date rows between unbounded preceding and current row) as total_supply
        from date_spine
        left join manual_vesting_data using (date)
    )
    , cumulative_supply_data as (
        select
            date
            , current_supply
            , total_supply
            , total_protocol_holdings
            , net_supply_change_native
            , sum(net_supply_change_native) over (order by date) as cumulative_net_supply_change_native
            , sum(total_protocol_holdings) over (order by date) as cumulative_total_protocol_holdings
        from {{ ref("fact_internet_computer_total_supply_data") }}
        left join forward_filled_supply_data using (date)
    )
    , final_supply_data as (
        select
            date
            , cumulative_net_supply_change_native
            , cumulative_total_protocol_holdings as total_protocol_holdings
            , coalesce(total_supply, 0) + coalesce(cumulative_net_supply_change_native, 0) as max_supply_native
            , coalesce(total_supply, 0) + coalesce(cumulative_net_supply_change_native, 0) as total_supply_native
            , coalesce(current_supply, 0) + coalesce(cumulative_net_supply_change_native, 0) - coalesce(cumulative_total_protocol_holdings, 0) as outstanding_supply_native
            , outstanding_supply_native as circulating_supply_native
        from cumulative_supply_data
    )
select
    date
    , max_supply_native
    , total_supply_native
    , total_protocol_holdings
    , outstanding_supply_native
    , circulating_supply_native
    , 'internet_computer' as chain
from final_supply_data
