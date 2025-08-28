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
        tags=["ez_metrics"]
    )
 }}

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
    )
select
    date
    , 'letsbonk' as artemis_id

    -- Usage Data
    , unique_tokens_created_per_day as coins_minted
    , total_migrated as tokens_graduated
    , migration_percent as graduation_percentage
    , launchpad_dau
    , launchpad_dau as dau
    , launchpad_volume as launchpad_volumes
    , launchpad_volume as volume
    , launchpad_txns
    , launchpad_txns as txns
    , avg_swap_size_usd as avg_swap_size

    -- Fee Data
    , launchpad_fees
    , launchpad_fees as fees

    -- Financial Statements
    , launchpad_fees as launchpad_revenue 
    , launchpad_fees as revenue
    , buybacks_native
    , buybacks
    
    -- Token Turnover/Other Data
    , aggregated_fdmc_usd as aggregated_fdmc

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from letsbonk
where letsbonk.date < to_date(sysdate())
