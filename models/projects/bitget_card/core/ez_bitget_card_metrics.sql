{{
    config(
        materialized="incremental",
        snowflake_warehouse='BITGET',
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- ============================================================================
-- Bitget Card EZ Metrics
-- ============================================================================
-- Daily metrics for the Bitget Card on Arbitrum, with date spine to fill gaps.
--
-- Lineage:
--   ez_decoded_event_logs (Flipside)
--     → fact_bitget_card_mints (NFT holder lookup)
--     → fact_bitget_card_spends (raw authorized spend events)
--       → fact_bitget_card_transfers (filtered to verified holders)
--         → agg_bitget_card_daily_metrics (daily aggregation)
--           → ez_bitget_card_metrics (this model, with date spine)
-- ============================================================================

{% set backfill_date = var("backfill_date", None) %}

{# DAA is computed from row-level transfers (not the agg) to avoid
   double-counting users who spend in multiple currencies on the same day.
   txns and transfer_volume can safely come from the agg since they
   are additive across currencies. #}
with bitget_card_dau as (
    select
        date,
        count(distinct from_address) as dau
    from {{ ref("fact_bitget_card_transfers") }}
    group by 1
),

bitget_card_metrics as (
    select
        a.date,
        d.dau,
        sum(a.txns) as txns,
        sum(a.transfer_volume) as transfer_volume
    from {{ ref("agg_bitget_card_daily_metrics") }} a
    left join bitget_card_dau d on a.date = d.date
    group by 1, 2
),

date_spine as (
    {{ custom_date_spine(ctes_list=[
            'bitget_card_metrics'
        ]
    ) }}
)

select
    date_spine.date,
    bitget_card_metrics.dau,
    bitget_card_metrics.txns,
    bitget_card_metrics.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join bitget_card_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
