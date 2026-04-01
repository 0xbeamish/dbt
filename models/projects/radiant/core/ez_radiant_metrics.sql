{{
    config(
        materialized="incremental",
        snowflake_warehouse="RADIANT",
        database="radiant",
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
    radiant_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_radiant_arbitrum_borrows_deposits_gold"),
                    ref("fact_radiant_bsc_borrows_deposits_gold"),
                    ref("fact_radiant_ethereum_borrows_deposits_gold"),
                ],
            )
        }}
    )
    , token_incentives as (
        select date, sum(amount_native) as amount_native, sum(amount_usd) as amount_usd 
        from {{ ref("fact_radiant_token_incentives") }}
        group by 1
    )
    , radiant_metrics as (
        select
            date
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
        from radiant_by_chain
        group by 1
    )
    , price_data as ({{ get_coingecko_metrics("radiant") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'token_incentives',
                'radiant_metrics',
                'price_data'
            ]
        ) }}
    )

select
    date_spine.date
    , 'radiant' as artemis_id
    -- Standardized metrics

    , radiant_metrics.daily_borrows_usd as lending_loans
    , radiant_metrics.daily_supply_usd as lending_deposits
    , price_data.price
    , price_data.market_cap
    , price_data.fdmc

     -- Supply data
    , token_incentives.amount_native as gross_emissions_native
    , token_incentives.amount_usd as gross_emissions

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join token_incentives using (date)
left join price_data using (date)
left join radiant_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())