{{
    config(
        materialized="incremental",
        snowflake_warehouse="MENTO",
        database="MENTO",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    spot_volume_spot_txn_spot_dau as (
        select 
            date
            , sum(spot_volume) as spot_volume
            , sum(spot_txns) as spot_txns
            , sum(spot_dau) as spot_dau
            , sum(cumulative_spot_volume) as cumulative_spot_volume
        from {{ref("fact_mento_spot_volume_spot_txn_spot_dau")}}
        group by 1
    )
    , stablecoin_metrics as (
        select
            date
            , sum(stablecoin_transfer_volume) as stablecoin_transfer_volume
            , sum(stablecoin_daily_txns) as stablecoin_daily_txns
            , sum(stablecoin_supply) as stablecoin_supply
            , sum(p2p_stablecoin_transfer_volume) as p2p_stablecoin_transfer_volume
            , sum(p2p_stablecoin_daily_txns) as p2p_stablecoin_daily_txns
            , sum(artemis_stablecoin_transfer_volume) as artemis_stablecoin_transfer_volume
            , sum(artemis_stablecoin_daily_txns) as artemis_stablecoin_daily_txns
        from {{ref("fact_mento_stablecoin_metrics")}}
        group by 1
    )

    , date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'spot_volume_spot_txn_spot_dau',
                'stablecoin_metrics'
            ]
        ) }}
    )

select
    date_spine.date
    , spot_volume_spot_txn_spot_dau.spot_volume
    , spot_volume_spot_txn_spot_dau.spot_txns
    , spot_volume_spot_txn_spot_dau.spot_dau
    , spot_volume_spot_txn_spot_dau.cumulative_spot_volume
    , stablecoin_metrics.stablecoin_transfer_volume
    , stablecoin_metrics.stablecoin_daily_txns
    , stablecoin_metrics.stablecoin_supply
    , stablecoin_metrics.p2p_stablecoin_transfer_volume
    , stablecoin_metrics.p2p_stablecoin_daily_txns
    , stablecoin_metrics.artemis_stablecoin_transfer_volume
    , stablecoin_metrics.artemis_stablecoin_daily_txns

    -- Timetamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join spot_volume_spot_txn_spot_dau using (date)
left join stablecoin_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
