{{
    config(
        materialized='incremental',
        snowflake_warehouse='BONK',
        database='LETSBONK',
        schema='core',
        alias='ez_metrics',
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
    letsbonk as (
        SELECT
            date,
            unique_tokens_created_per_day,
            total_migrated,
            migration_percent,
            launchpad_dau,
            launchpad_volume,
            launchpad_txns,
            avg_swap_size_usd,
            launchpad_fees,
            buybacks_native,
            buybacks,
            aggregated_fdmc_usd
        FROM {{ ref('fact_letsbonk_metrics') }}
    ),
    date_spine as (
        {{ custom_date_spine(ctes_list=[
                'letsbonk'
            ]
        ) }}
    )
select
    date_spine.date
    , 'letsbonk' as artemis_id

    -- Usage Data
    , letsbonk.unique_tokens_created_per_day as coins_minted
    , letsbonk.total_migrated as tokens_graduated
    , letsbonk.migration_percent as graduation_percentage
    , letsbonk.launchpad_dau
    , letsbonk.launchpad_dau as dau
    , letsbonk.launchpad_volume as launchpad_volumes
    , letsbonk.launchpad_volume as volume
    , letsbonk.launchpad_txns
    , letsbonk.launchpad_txns as txns
    , letsbonk.avg_swap_size_usd as avg_swap_size

    -- Fee Data
    , letsbonk.launchpad_fees
    , letsbonk.launchpad_fees as fees

    -- Financial Statements
    , letsbonk.launchpad_fees as launchpad_revenue
    , letsbonk.launchpad_fees as revenue
    , letsbonk.buybacks_native
    , letsbonk.buybacks

    -- Token Turnover/Other Data
    , letsbonk.aggregated_fdmc_usd as aggregated_fdmc

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join letsbonk using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
