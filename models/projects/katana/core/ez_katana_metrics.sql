{{
    config(
        materialized="incremental",
        snowflake_warehouse="DAILY_L1",
        database="katana",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= '2024-01-01'
        AND date < to_date(sysdate())
    )
    , artemis_tvl AS ({{ get_artemis_tvl_for_chain("katana") }})
    , stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("katana", backfill_date) }})
SELECT
    date_spine.date
    , 'katana' AS artemis_id

    -- TVL
    , artemis_tvl.chain_tvl AS chain_tvl
    , artemis_tvl.chain_tvl AS tvl

    -- Stablecoin Metrics
    , stablecoin_data.stablecoin_total_supply
    , stablecoin_data.stablecoin_txns
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.stablecoin_transfer_volume
    , stablecoin_data.stablecoin_tokenholder_count
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.artemis_stablecoin_txns
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_txns
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_tokenholder_count
    , stablecoin_data.p2p_stablecoin_total_supply

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN artemis_tvl USING (date)
LEFT JOIN stablecoin_data USING (date)
WHERE true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
