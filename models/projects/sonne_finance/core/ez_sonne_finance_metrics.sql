{{
    config(
        materialized="incremental",
        snowflake_warehouse="SONNE_FINANCE",
        database="sonne_finance",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    sonne_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_sonne_base_borrows_deposits"),
                    ref("fact_sonne_optimism_borrows_deposits"),
                ],
            )
        }}
    )
    , sonne_metrics as (
        select
            date
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
            , sum(tvl) as tvl
            , sum(interest_rate_fees) as interest_rate_fees
            , sum(reserve_factor_fees) as revenue
        from sonne_by_chain
        group by 1
    )
    , price_data as ({{ get_coingecko_metrics("sonne-finance") }})
    , date_spine as (
        {{ custom_date_spine(ctes_list=["sonne_metrics", "price_data"]) }}
    )
select
    ds.date
    , 'sonne' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc

    --Usage Data

    -- Sonne finance was hacked on 2024-05-13. For some reason the contracts still return values so must hardcode 0 post-hack

    , case when ds.date <= '2024-05-13' then sonne_metrics.daily_borrows_usd else 0 end as lending_loans
    , case when ds.date <= '2024-05-13' then sonne_metrics.daily_supply_usd else 0 end as lending_deposits
    , case when ds.date <= '2024-05-13' then sonne_metrics.tvl else 0 end as tvl

    --Fee Metrics
    , case when ds.date <= '2024-05-13' then sonne_metrics.interest_rate_fees else 0 end as lending_interest_fees
    , case when ds.date <= '2024-05-13' then sonne_metrics.interest_rate_fees else 0 end as fees
    
    --Financial Metrics
    , case when ds.date <= '2024-05-13' then sonne_metrics.revenue else 0 end as revenue


    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join sonne_metrics using (date)
left join price_data using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())