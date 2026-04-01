{{
    config(
        materialized='incremental',
        snowflake_warehouse='X_SMALL',
        database='uwulend',
        schema='core',
        alias='ez_metrics',
        incremental_strategy='merge',
        unique_key='date',
        on_schema_change='append_new_columns',
        merge_update_columns=var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=['ez_metrics', 'ai_agent_enabled', 'production']
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    uwulend_by_chain as (
        {{
            dbt_utils.union_relations(
                relations=[
                    ref("fact_uwu_lend_ethereum_borrows_deposits_gold"),
                ],
            )
        }}
    )
    , uwulend_metrics as (
        select
            date
            , sum(daily_borrows_usd) as daily_borrows_usd
            , sum(daily_supply_usd) as daily_supply_usd
        from uwulend_by_chain
        group by 1
    )
    , price_data as ({{ get_coingecko_metrics("uwu-lend") }})
    , date_spine as (
        select
            date
        from {{ ref("dim_date_spine") }}
        where date between '2022-09-20' and to_date(sysdate())
    )

select
    ds.date
    , 'uwulend' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc
    , price_data.token_volume

    --Usage Data
    , uwulend_metrics.daily_borrows_usd as lending_loans
    , uwulend_metrics.daily_supply_usd as lending_deposits
    
    -- Other data
    , price_data.token_turnover_fdv
    , price_data.token_turnover_circulating

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine ds
left join uwulend_metrics using (date)
left join price_data using (date)
where ds.date < to_date(sysdate())
{{ ez_metrics_incremental('ds.date', backfill_date)}}