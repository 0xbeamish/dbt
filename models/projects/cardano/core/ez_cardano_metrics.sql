{{
    config(
        materialized="incremental",
        snowflake_warehouse="CARDANO",
        database="cardano",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date,
            max(coalesce(txns, 0)) as txns,
            max(coalesce(daa, 0)) as dau,
            max(coalesce(gas_usd, 0)) as fees,
            max(coalesce(gas, 0)) as fees_native,
            max(coalesce(revenue_native, 0)) as revenue_native,
            max(coalesce(revenue, 0)) as revenue,
            max(coalesce(total_supply_native, 0)) as total_supply_native,
            max(coalesce(issued_supply_native, 0)) as issued_supply_native,
            max(coalesce(circulating_supply_native, 0)) as circulating_supply_native,
            max(coalesce(treasury_native, 0)) as treasury_native,
            max(coalesce(gross_emissions_native, 0)) as gross_emissions_native,
            'cardano' as chain
        from (
            {{
                dbt_utils.union_relations(
                    relations=[
                        ref("fact_cardano_daa"),
                        ref("fact_cardano_txns"),
                        ref("fact_cardano_fees_and_revenue"),
                        ref("fact_cardano_supply")
                    ]
                )
            }}
        )
        group by 1
    )
    , price_data as ({{ get_coingecko_metrics("cardano") }})
    , defillama_data as ({{ get_defillama_metrics("cardano") }})
    , github_data as ({{ get_github_metrics("cardano") }})
    , nft_metrics as ({{ get_nft_metrics("cardano") }})
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date >= (select min(date) from fundamental_data)
        and date < to_date(sysdate())
    )

select
    ds.date
    , 'cardano' as artemis_id

    --Market Data
    , p.price
    , p.market_cap as market_cap
    , p.fdmc
    , p.token_volume

    --Usage Data
    , f.dau as chain_dau
    , f.dau
    , f.txns as chain_txns
    , f.txns
    , d.tvl
    , f.fees / NULLIF(f.txns, 0) as chain_avg_txn_fee
    , d.dex_volumes as chain_spot_volume
    , n.nft_trading_volume as chain_nft_trading_volume

    --Fee Data
    , f.fees_native
    , f.fees as chain_fees
    , f.fees

    --Financial Statement
    , f.revenue AS passive_revenue
    , f.fees - f.revenue AS active_revenue
    , f.fees AS revenue
    , f.revenue_native AS revenue_native

    --Supply Data
    , f.gross_emissions_native
    , f.total_supply_native
    , f.issued_supply_native as outstanding_supply_native
    , f.circulating_supply_native
    
    --Treasury Data
    , f.treasury_native * p.price AS treasury
    , 0 * p.price AS net_treasury
    , f.treasury_native * p.price AS own_token_treasury

     -- Developer Metrics
    , g.weekly_commits_core_ecosystem
    , g.weekly_commits_sub_ecosystem
    , g.weekly_developers_core_ecosystem
    , g.weekly_developers_sub_ecosystem

    --Token Turnover/Other Data
    , p.token_turnover_circulating
    , p.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join fundamental_data f using(date)
left join price_data p using(date)
left join defillama_data d using(date)
left join github_data g using(date)
left join nft_metrics n using(date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date, custom_healing_days=2) }}
and ds.date < to_date(sysdate())