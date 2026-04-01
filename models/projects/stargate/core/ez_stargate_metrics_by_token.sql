
{{
    config(
        materialized="table",
        snowflake_warehouse="STARGATE",
        database="stargate",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with
treasury_models as (
    {{
        dbt_utils.union_relations(
            relations=[
                ref("fact_stargate_v2_arbitrum_treasury_balance"),
                ref("fact_stargate_v2_avalanche_treasury_balance"),
                ref("fact_stargate_v2_base_treasury_balance"),
                ref("fact_stargate_v2_bsc_treasury_balance"),
                ref("fact_stargate_v2_ethereum_treasury_balance"),
                ref("fact_stargate_v2_optimism_treasury_balance"),
                ref("fact_stargate_v2_polygon_treasury_balance"),
                ref("fact_stargate_v2_mantle_treasury_balance"),
            ],
        )
    }}
)
, treasury_metrics as (
    select
        date
        , case when lower(symbol) = 'weth' then 'ETH' else upper(symbol) end as token
        , sum(balance_native) as treasury_native
        , sum(balance) as treasury
    from treasury_models
    left join {{ ref("dim_coingecko_token_map")}} using (contract_address, chain)
    where balance > 2 and balance is not null
    group by date, token
)
, filtered_treasury as (
    select * from treasury_metrics where treasury > 1000
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['filtered_treasury'], column_name='token') }}
)

select
    date_spine.date
    , 'stargate' as artemis_id
    , date_spine.token

    --Standardized Metrics

    -- Treasury Data
    , filtered_treasury.treasury

from date_spine
left join filtered_treasury
    on date_spine.date = filtered_treasury.date
    and date_spine.token = filtered_treasury.token
where {{ filter_null_metrics(['filtered_treasury']) }}
