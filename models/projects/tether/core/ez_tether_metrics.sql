{{
    config(
        materialized = 'incremental',
        database = 'tether',
        schema = 'core',
        snowflake_warehouse = 'TETHER',
        alias = 'ez_metrics',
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
    stablecoin_issuer_metrics as (
        {{ get_stablecoin_metrics_by_issuer(('USDT','EURT'), 'tether', backfill_date) }}
    )
    , tether_metrics_by_chain as (
        select 
            date, 
            sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change,
            sum(tokenized_market_cap) as tokenized_market_cap
        from {{ ref('ez_tether_metrics_by_chain') }}
        group by date
    )
    , date_spine as (
        select date
        from {{ ref("dim_date_spine") }}
        where date >= '2021-11-08' AND date < to_date(sysdate())
    )

SELECT
    date_spine.date
    , 'tether' as artemis_id

    -- Stablecoin Issuer Metrics
    , stablecoin_issuer_metrics.stablecoin_transfer_volume
    , stablecoin_issuer_metrics.stablecoin_txns
    , stablecoin_issuer_metrics.stablecoin_dau
    , stablecoin_issuer_metrics.stablecoin_mau
    , stablecoin_issuer_metrics.artemis_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.artemis_stablecoin_txns
    , stablecoin_issuer_metrics.artemis_stablecoin_dau
    , stablecoin_issuer_metrics.artemis_stablecoin_mau
    , stablecoin_issuer_metrics.p2p_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.p2p_stablecoin_txns
    , stablecoin_issuer_metrics.p2p_stablecoin_dau
    , stablecoin_issuer_metrics.p2p_stablecoin_mau
    , stablecoin_issuer_metrics.stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_total_supply
    , stablecoin_issuer_metrics.stablecoin_total_supply

    -- Standardized Metrics
    , tether_metrics_by_chain.tokenized_market_cap_net_change
    , tether_metrics_by_chain.tokenized_market_cap

    -- Timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine
LEFT JOIN stablecoin_issuer_metrics USING (date)
LEFT JOIN tether_metrics_by_chain USING (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date < to_date(sysdate())