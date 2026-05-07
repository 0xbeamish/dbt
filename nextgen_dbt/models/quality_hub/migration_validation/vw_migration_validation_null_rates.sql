{{ config(
    alias="vw_migration_validation_null_rates",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    NULL fraction by chain for each tracked cube column. The token_symbol NULL
    pattern is the #4240 signature.

    Grain: (date, cube, column, chain). One row per (block_date, chain, column).
    cube label is hard-coded for Phase 1 — only one cube is tracked.

    Cross-ref: Lens B §1.2 row 3.
#}

with agg as (
    select
        block_date,
        chain,
        count(*) as row_count,
        sum(case when amount_usd is null          then 1 else 0 end) as amount_usd,
        sum(case when transfer_volume_usd is null then 1 else 0 end) as transfer_volume_usd,
        sum(case when token_symbol is null        then 1 else 0 end) as token_symbol
    from {{ ref('agg_daily_token_transfer_metrics') }}
    where block_date >= dateadd('day', -30, current_date)
    group by 1, 2
)

select
    block_date,
    'agg_daily_token_transfer_metrics' as cube,
    column_name,
    chain,
    row_count,
    null_count,
    null_count::float / nullif(row_count, 0) as null_rate
from agg
unpivot (null_count for column_name in (amount_usd, transfer_volume_usd, token_symbol))
