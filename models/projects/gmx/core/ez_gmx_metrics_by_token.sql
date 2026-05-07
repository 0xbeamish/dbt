{{
    config(
        materialized="table",
        snowflake_warehouse="GMX",
        database="gmx",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with perp_metrics as (
    select
        date,
        token,
        sum(perp_volume) as perp_volume,
        count(distinct trader) as perp_dau,
        count(distinct tx_hash) as perp_txns
    from {{ ref('fact_gmx_all_versions_perp_trades_by_token') }}
    group by 1, 2
),
open_interest as (
    select
        date,
        token,
        sum(open_interest) as open_interest
    from {{ ref('fact_gmx_v2_markets_info_by_token') }}
    group by 1, 2
),
date_spine as (
    {{ custom_date_spine(ctes_list=['perp_metrics', 'open_interest'], column_name='token') }}
)

select
    date_spine.date,
    'gmx' as artemis_id,
    date_spine.token,
    perp_metrics.perp_volume,
    perp_metrics.perp_dau,
    perp_metrics.perp_txns,
    open_interest.open_interest
from date_spine
left join perp_metrics
    on date_spine.date = perp_metrics.date
    and date_spine.token = perp_metrics.token
left join open_interest
    on date_spine.date = open_interest.date
    and date_spine.token = open_interest.token
where {{ filter_null_metrics(['perp_metrics', 'open_interest']) }}
