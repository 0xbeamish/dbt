{{
    config(
        materialized="table",
        snowflake_warehouse="JUPITER",
        database="jupiter",
        schema="core",
        alias="ez_metrics_by_token",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

-- TODO: add aggregator metrics, dca metrics, limit order metrics

with jupiter_perps as (
    SELECT
        block_timestamp::date as date
        , chain
        , app
        , upper(symbol) as token
        , mint as token_address
        , sum(fee_usd) as perp_fees
        , sum(size_usd) as perp_volume
        , count(distinct owner) as perp_dau
    FROM {{ ref('fact_jupiter_perps_txs') }} t
    LEFT JOIN {{ source('SOLANA_FLIPSIDE_PRICE', 'ez_asset_metadata') }} m ON m.token_address = t.mint
    GROUP BY 1,2,3,4,5
)
{# Note on open_interest methodology:
   fact_jupiter_perps_markets.open_interest_usd = aumUsd * utilizationPct, which represents
   the utilization of each JLP pool token (including stablecoin collateral USDC/USDT).
   This matches the aggregate ez_jupiter_metrics.open_interest behavior. For actual perp
   notional OI by market, a future refactor could use guaranteedUsd (longs) + globalShortSizes (shorts). #}
, open_interest as (
    SELECT
        date
        , mint as token_address
        , sum(open_interest_usd) as open_interest
    FROM {{ ref('fact_jupiter_perps_markets') }}
    GROUP BY 1, 2
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['jupiter_perps'], column_name='token') }}
)

SELECT
    date_spine.date
    , jupiter_perps.chain
    , jupiter_perps.app
    , date_spine.token
    , jupiter_perps.token_address

    -- Standardized Metrics
    , jupiter_perps.perp_fees
    , jupiter_perps.perp_volume
    , jupiter_perps.perp_dau
    , open_interest.open_interest

FROM date_spine
LEFT JOIN jupiter_perps
    ON date_spine.date = jupiter_perps.date
    AND date_spine.token = jupiter_perps.token
LEFT JOIN open_interest
    ON date_spine.date = open_interest.date
    AND jupiter_perps.token_address = open_interest.token_address
WHERE {{ filter_null_metrics(['jupiter_perps']) }}