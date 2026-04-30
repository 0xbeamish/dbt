{{
    config(
        materialized="incremental",
        snowflake_warehouse='BITGET',
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        incremental_strategy="merge",
        unique_key=["date", "token"],
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- ============================================================================
-- Bitget Card EZ Metrics by Currency
-- ============================================================================
-- Daily metrics broken down by fiat token (USD, EUR, CHF, CNY).
-- Enables the API to show volume by settlement token.
-- ============================================================================

{% set backfill_date = var("backfill_date", None) %}

with transfer_data as (
    select
        date,
        token,
        dau,
        txns,
        transfer_volume
    from {{ ref("agg_bitget_card_daily_metrics") }}
),

date_spine as (
    {{ custom_date_spine(ctes_list=['transfer_data'], column_name='token') }}
)

select
    date_spine.date,
    date_spine.token,
    transfer_data.dau,
    transfer_data.txns,
    transfer_data.transfer_volume,
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine
left join transfer_data
    on date_spine.date = transfer_data.date
    and date_spine.token = transfer_data.token
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
