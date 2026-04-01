{{
    config(
        materialized = 'incremental',
        database="RESULTS",
        schema="EZ_METRICS",
        snowflake_warehouse = 'BENJI',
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
    stablecoin_data AS (
        {{ get_stablecoin_metrics("BENJI", breakdown='symbol', backfill_date=backfill_date) }}
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM stablecoin_data) AND date < to_date(sysdate())
    )
SELECT
    ds.date
    , 'benji' AS artemis_id

    -- Stablecoin Metrics
    , sd.stablecoin_transfer_volume
    , sd.stablecoin_txns
    , sd.stablecoin_dau
    , sd.stablecoin_mau
    , sd.artemis_stablecoin_transfer_volume
    , sd.artemis_stablecoin_txns
    , sd.artemis_stablecoin_dau
    , sd.artemis_stablecoin_mau
    , sd.p2p_stablecoin_transfer_volume
    , sd.p2p_stablecoin_txns
    , sd.p2p_stablecoin_dau
    , sd.p2p_stablecoin_mau
    , sd.tokenholder_count
    , sd.p2p_tokenholder_count
    , sd.stablecoin_total_supply
    , sd.p2p_stablecoin_total_supply

    , SYSDATE() AS created_on
    , SYSDATE() AS modified_on
FROM date_spine ds
LEFT JOIN stablecoin_data sd USING (date)
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < to_date(sysdate())
