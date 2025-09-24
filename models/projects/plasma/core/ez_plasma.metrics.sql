{{
    config(
        materialized="incremental",
        snowflake_warehouse="PLASMA",
        database="plasma",
        schema="core",
        alias="ez_metrics",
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
stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("plasma", backfill_date) }})
, fundamental_data AS (
    select
        date
        , txns
        , dau
        , fees_native
        , fees
    from {{ ref("fact_plasma_fundamental_metrics") }}
)

{% set backfill_date = var("backfill_date", None) %}

select
    date
    , txns
    , dau
    , fees_native
    , fees

    , stablecoin_transfer_volume
    , stablecoin_txns
    , stablecoin_dau
    , artemis_stablecoin_transfer_volume
    , artemis_stablecoin_txns
    , artemis_stablecoin_dau
    , p2p_stablecoin_transfer_volume
    , p2p_stablecoin_txns
    , p2p_stablecoin_dau
    , stablecoin_tokenholder_count
    , p2p_stablecoin_tokenholder_count
    , p2p_stablecoin_total_supply
    , stablecoin_total_supply
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from stablecoin_data
left join fundamental_data using (date)
where true
{{ ez_metrics_incremental('date', backfill_date) }}
and date < to_date(sysdate())
