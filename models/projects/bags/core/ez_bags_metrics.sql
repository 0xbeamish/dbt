{{
    config(
        materialized='incremental',
        snowflake_warehouse='BAGS',
        database="RESULTS",
        schema="EZ_METRICS",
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

with
    date_spine as (
        select date
        from {{ ref('dim_date_spine') }}
        where date between '2025-05-11' and to_date(sysdate()) - 1
    ),

    coins_minted as (
        select
            date,
            count(distinct mint_address) as coins_minted
        from {{ ref('fact_bags_coins_minted') }}
        group by 1
    ),

    tokens_graduated as (
        select
            date,
            count(distinct mint_address) as tokens_graduated
        from {{ ref('fact_bags_tokens_graduated') }}
        group by 1
    ),

    swap_metrics as (
        select
            date,
            dau,
            txns
        from {{ ref('fact_bags_swap_metrics') }}
    ),

    fees_and_volume as (
        select
            date,
            volume_usd,
            trading_fees_usd,
            protocol_fees_usd,
            referral_fees_usd,
            total_fees_usd
        from {{ ref('fact_bags_fees_and_volume') }}
    )

select
    date_spine.date
    , 'bags' as artemis_id

    -- Usage Data
    , coalesce(coins_minted.coins_minted, 0) as coins_minted
    , coalesce(tokens_graduated.tokens_graduated, 0) as tokens_graduated
    , case
        when coalesce(coins_minted.coins_minted, 0) > 0
        then coalesce(tokens_graduated.tokens_graduated, 0)::float / coins_minted.coins_minted
        else 0
      end as graduation_percentage
    , coalesce(swap_metrics.dau, 0) as launchpad_dau
    , coalesce(swap_metrics.dau, 0) as dau
    , coalesce(fees_and_volume.volume_usd, 0) as launchpad_volumes
    , coalesce(fees_and_volume.volume_usd, 0) as volume
    , coalesce(swap_metrics.txns, 0) as launchpad_txns
    , coalesce(swap_metrics.txns, 0) as txns

    -- Fee Data
    , coalesce(fees_and_volume.total_fees_usd, 0) as launchpad_fees
    , coalesce(fees_and_volume.total_fees_usd, 0) as fees
    , coalesce(fees_and_volume.trading_fees_usd, 0) as trading_fees
    , coalesce(fees_and_volume.protocol_fees_usd, 0) as protocol_fees
    , coalesce(fees_and_volume.referral_fees_usd, 0) as referral_fees

    -- Financial Statements
    , coalesce(fees_and_volume.protocol_fees_usd, 0) as revenue

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join coins_minted on date_spine.date = coins_minted.date
left join tokens_graduated on date_spine.date = tokens_graduated.date
left join swap_metrics on date_spine.date = swap_metrics.date
left join fees_and_volume on date_spine.date = fees_and_volume.date
