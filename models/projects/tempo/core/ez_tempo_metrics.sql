{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        database="RESULTS",
        schema="EZ_METRICS",
        snowflake_warehouse=var('tempo_warehouse', 'NEXTGEN_TEMPO_SMALL'),
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
        unique_key=["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change="append_new_columns",
        full_refresh=var("full_refresh", false),
    )
}}

{% set backfill_date = var("backfill_date", none) %}

with
stablecoin_data as ({{ get_stablecoin_metrics_by_chain("tempo", backfill_date) }})
, fundamental_data as (
    select
        date
        , txns
        , dau
        , fees_native
        , base_fees_native
        , priority_fees_native
    from {{ ref("fact_tempo_fundamental_metrics") }}
)
, new_tokens as (
    select
        date(block_timestamp) as date
        , count(distinct token) as tokens_created
    from {{ ref("fact_tempo_new_tokens") }}
    group by 1
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    -- Tempo had data before this date, but 2026-03-18 was the main public launch
    -- and the day metrics actually started to matter
    where date >= '2026-03-18'
    and date < to_date(sysdate())
)
select
    ds.date
    , 'tempo' as artemis_id

    -- Usage Data
    , f.txns
    , f.dau
    , f.fees_native
    , f.fees_native as fees
    , f.base_fees_native as passive_revenue
    , f.base_fees_native as burned_fee_allocation
    , f.priority_fees_native as active_revenue
    , f.priority_fees_native as validator_fee_allocation
    , f.base_fees_native + f.priority_fees_native as revenue
    , nt.tokens_created

    -- Stablecoin Data
    , sb.stablecoin_transfer_volume
    , sb.stablecoin_total_supply
    , sb.stablecoin_txns
    , sb.stablecoin_dau
    , sb.artemis_stablecoin_transfer_volume
    , sb.artemis_stablecoin_txns
    , sb.artemis_stablecoin_dau
    , sb.p2p_stablecoin_transfer_volume
    , sb.p2p_stablecoin_txns
    , sb.p2p_stablecoin_dau
    , sb.stablecoin_tokenholder_count
    , sb.p2p_stablecoin_tokenholder_count
    , sb.p2p_stablecoin_total_supply

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join fundamental_data f using (date)
left join stablecoin_data sb using (date)
left join new_tokens nt using (date)
where ds.date < to_date(sysdate())
{{ ez_metrics_incremental('ds.date', backfill_date) }}
