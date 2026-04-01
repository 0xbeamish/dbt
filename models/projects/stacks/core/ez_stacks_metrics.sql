{{
    config(
        materialized="incremental",
        snowflake_warehouse="STACKS",
        database="stacks",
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
    fundamental_data as (
        select
            date,
            max(txns) as txns,
            max(daa) as dau,
            max(fees) as fees,
            max(native_token_fees) as fees_native,
            'stacks' as chain
        from
            (
                {{
                    dbt_utils.union_relations(
                        relations=[
                            ref("fact_stacks_daa_txns"),
                            ref("fact_stacks_native_fees"),
                        ]
                    )
                }}
            )
        group by 1
    ),
    price_data as ({{ get_coingecko_metrics("blockstack") }}),
    defillama_data as ({{ get_defillama_metrics("stacks") }}),
    github_data as ({{ get_github_metrics("stacks") }}),
    rolling_metrics as ({{ get_rolling_active_address_metrics("stacks") }})
    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'price_data',
                'defillama_data',
                'github_data',
                'rolling_metrics'
            ]
        ) }}
    )
select
    date_spine.date
    , 'stacks' as artemis_id

    --Market Data Metrics
    , price
    , market_cap as market_cap
    , fdmc
    , token_volume

    --Usage Data
    , dau as chain_dau
    , dau
    , wau as chain_wau
    , wau
    , mau as chain_mau
    , mau
    , txns as chain_txns
    , txns
    , dd.tvl as tvl
    , dd.dex_volumes as chain_spot_volume
    , fees / txns chain_avg_txn_fee

    --Fee Data
    , fees_native
    , fees as chain_fees
    , fees

    --Fee Allocation
    , fees as validator_fee_allocation
    
    -- Developer Metrics
    , weekly_commits_core_ecosystem
    , weekly_commits_sub_ecosystem
    , weekly_developers_core_ecosystem
    , weekly_developers_sub_ecosystem

    --Token Turnover/Other Data
    , token_turnover_circulating

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join price_data pd using (date)
left join defillama_data dd using (date)
left join github_data gd using (date)
left join rolling_metrics rm using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
