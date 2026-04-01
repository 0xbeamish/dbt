{{
    config(
        materialized="incremental",
        unique_key=["date", "symbol"],
        database="polygon",
        schema="core",
        alias="ez_stablecoin_metrics_by_currency",
        snowflake_warehouse="STABLECOIN_V2_LG_2",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

with stablecoin_data as (
    {{stablecoin_metrics_by_currency("polygon")}}
)
, date_spine as (
    {{ custom_date_spine(ctes_list=['stablecoin_data'], column_name='symbol') }}
)

select
    date_spine.date
    , date_spine.symbol
    , stablecoin_data.stablecoin_dau
    , stablecoin_data.stablecoin_transfer_volume
    , stablecoin_data.stablecoin_daily_txns
    , stablecoin_data.stablecoin_avg_txn_value
    , stablecoin_data.artemis_stablecoin_dau
    , stablecoin_data.artemis_stablecoin_transfer_volume
    , stablecoin_data.artemis_stablecoin_daily_txns
    , stablecoin_data.artemis_stablecoin_avg_txn_value
    , stablecoin_data.p2p_stablecoin_dau
    , stablecoin_data.p2p_stablecoin_transfer_volume
    , stablecoin_data.p2p_stablecoin_daily_txns
    , stablecoin_data.p2p_stablecoin_avg_txn_value
    , stablecoin_data.stablecoin_supply
    , stablecoin_data.p2p_stablecoin_supply
from date_spine
left join stablecoin_data using (date, symbol)
where date_spine.date < to_date(sysdate())
{% if is_incremental() %}
    and date_spine.date >= (select dateadd('day', -3, max(date)) from {{ this }})
{% endif %}
