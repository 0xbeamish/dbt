{{
    config(
        materialized="table",
        snowflake_warehouse="KRAKEN",
        database="RESULTS",
        schema="EZ_METRICS_BY_DIMENSION",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

/*
    Per-token breakdown of Kraken spot exchange activity.

    Kraken has spot-only coverage in CCData (futures pulled from Crypto.com
    at the protocol level, not by token). This model surfaces per-token
    spot volume, trade counts, and directional (buy/sell) breakdowns that
    are aggregated away in the main ez_kraken_metrics model.

    Grain: (date, market, token) where token is the base currency of each
    trading pair (e.g., 'BTC', 'ETH', 'SOL').
*/

with spot_volume_data as (
    {{ get_cex_spot_metrics_by_token("kraken") }}
)
, spot_trades_data as (
    {{ get_cex_spot_trades_by_token("kraken") }}
)
, date_spine as (
    select
        d.date
        , dims.market
        , dims.token
    from {{ ref('dim_date_spine') }} d
    cross join (
        select distinct market, token
        from spot_volume_data
    ) dims
    where d.date >= (select min(date) from spot_volume_data)
    and d.date < to_date(sysdate())
)

select
    date_spine.date
    , 'kraken' as artemis_id
    , date_spine.market
    , date_spine.token

    -- Spot volume (USD) and native-unit breakdown
    , spot_volume_data.spot_volume
    , spot_volume_data.spot_volume_native
    , spot_trades_data.spot_volume_buy_native
    , spot_trades_data.spot_volume_sell_native

    -- Trade counts (total + directional)
    , spot_trades_data.spot_txns
    , spot_trades_data.spot_txns_buy
    , spot_trades_data.spot_txns_sell

    -- Derived: buy-share of volume (0-1), useful retail-sentiment proxy
    , case
        when coalesce(spot_trades_data.spot_volume_buy_native, 0)
             + coalesce(spot_trades_data.spot_volume_sell_native, 0) = 0
        then null
        else spot_trades_data.spot_volume_buy_native
             / nullif(
                 spot_trades_data.spot_volume_buy_native
                 + spot_trades_data.spot_volume_sell_native,
                 0
             )
      end as buy_volume_share

from date_spine
left join spot_volume_data
    on date_spine.date = spot_volume_data.date
    and date_spine.market = spot_volume_data.market
    and date_spine.token = spot_volume_data.token
left join spot_trades_data
    on date_spine.date = spot_trades_data.date
    and date_spine.market = spot_trades_data.market
    and date_spine.token = spot_trades_data.token
where {{ filter_null_metrics(['spot_volume_data', 'spot_trades_data']) }}
