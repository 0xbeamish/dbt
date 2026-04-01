{{
    config(
        materialized="table",
        snowflake_warehouse="X_SMALL",
        database="uwulend",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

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
    , date_spine as (
        select
            date,
            chain
        from {{ ref("dim_date_spine") }}
        cross join (select distinct chain from uwulend_by_chain)
        where date >= (select min(date) from uwulend_by_chain)
        and date < to_date(sysdate())
    )
select
    dcs.date
    , 'uwulend' as artemis_id
    , dcs.chain

    --Usage Data
    , uwulend_by_chain.daily_borrows_usd as lending_loans
    , uwulend_by_chain.daily_supply_usd as lending_deposits

from date_spine dcs
left join uwulend_by_chain uwulend_by_chain on dcs.date = uwulend_by_chain.date and dcs.chain = uwulend_by_chain.chain