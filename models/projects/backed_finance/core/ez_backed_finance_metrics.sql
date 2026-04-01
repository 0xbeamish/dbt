{{
    config(
        materialized="incremental",
        snowflake_warehouse="BACKED_FINANCE",
        database="RESULTS",
        schema="EZ_METRICS",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        group="ez_metrics",
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH
    tokenized_market_cap AS (
        SELECT
            date
            , SUM(balance) AS tokenized_market_cap
        FROM {{ ref("fact_xstocks_balances") }}
        GROUP BY 1
    )
    , unique_holders AS (
        SELECT
            date
            , COUNT(DISTINCT owner) AS token_holder_count
        FROM {{ ref("fact_xstocks_unique_holders") }}
        GROUP BY 1
    )
    , dex_volumes AS (
        SELECT
            date
            , SUM(dex_volumes) AS dex_volumes
            , SUM(COALESCE(dex_volumes_native, 0)) / NULLIF(AVG(COALESCE(equity_volumes_native, 0)), 0) AS dex_to_equity_volume_ratio --have to take avg as if TSLAx trades on multiple DEXes then you get duplicate equity volumes for individual DEXes
        FROM {{ ref("fact_xstocks_agg_volumes") }}
        GROUP BY 1
    )
    , number_of_tokenized_companies AS (
        SELECT
            date
            , COUNT(DISTINCT token) AS num_of_tokenized_companies
        FROM {{ ref("fact_xstocks_balances") }}
        GROUP BY 1
    )
    , net_flows AS (
        SELECT
            date
            , SUM(mints - burns) AS net_supply_change
            , SUM(mints_native - burns_native) AS net_supply_change_native
        FROM {{ ref("fact_xstocks_net_flows") }}
        GROUP BY 1
    )
    , arb_opportunities AS (
        SELECT
            date
            , AVG(ABS(equity_close - tokenized_close)) AS arbitrage_opportunity
        FROM {{ ref("fact_xstocks_arbitrage_metrics") }}
        GROUP BY 1
    )
    , kamino_tvl AS (
        SELECT
            date
            , SUM(balance_native) AS balance_native
            , SUM(balance) AS balance
        FROM {{ ref("fact_xstocks_kamino_tvl") }}
        GROUP BY 1
    )
    , cex_aum AS (
        SELECT
            date
            , SUM(aum) AS cex_aum
            , SUM(CASE WHEN label = 'Kraken' THEN aum ELSE 0 END) AS kraken_aum
            , SUM(CASE WHEN label = 'Bybit' THEN aum ELSE 0 END) AS bybit_aum
            , SUM(CASE WHEN label = 'Gateio' THEN aum ELSE 0 END) AS gateio_aum
        FROM {{ ref("fact_xstocks_cex_aum") }}
        GROUP BY 1
    )
    , defi_tvl AS (
        SELECT
            date
            , SUM(tvl) AS defi_tvl
        FROM {{ ref("fact_xstocks_defi_tvl") }}
        GROUP BY 1
    )
    , onchain_volume AS (
        SELECT
            date
            , SUM(transfer_volume_usd) AS onchain_transfer_volume
            , SUM(num_transfers) AS num_transfers
            , SUM(unique_senders) AS unique_senders
        FROM {{ ref("fact_xstocks_onchain_volume") }}
        GROUP BY 1
    )
    , date_spine AS (
        SELECT
            date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM tokenized_market_cap)
          AND date < TO_DATE(SYSDATE())
    )
SELECT
    ds.date
    , 'backed_finance' AS artemis_id
    , tm.tokenized_market_cap
    , tm.tokenized_market_cap - LAG(tm.tokenized_market_cap) IGNORE NULLS OVER (ORDER BY ds.date) AS tokenized_market_cap_net_change
    , uh.token_holder_count AS tokenized_equities_holder_count
    , dv.dex_volumes AS tokenized_shares_trading_volume
    , dv.dex_to_equity_volume_ratio
    , ntc.num_of_tokenized_companies
    , nf.net_supply_change AS net_tokenization
    , nf.net_supply_change_native AS net_shares_added
    , ao.arbitrage_opportunity AS avg_tokenization_parity_gap
    , k.balance_native AS lending_supply_native
    , k.balance AS lending_supply
    , ca.cex_aum
    , ca.kraken_aum
    , ca.bybit_aum
    , ca.gateio_aum
    , dt.defi_tvl
    , ov.onchain_transfer_volume
    , ov.num_transfers
    , ov.unique_senders

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
FROM date_spine ds
LEFT JOIN tokenized_market_cap tm ON ds.date = tm.date
LEFT JOIN unique_holders uh ON ds.date = uh.date
LEFT JOIN dex_volumes dv ON ds.date = dv.date
LEFT JOIN net_flows nf ON ds.date = nf.date
LEFT JOIN arb_opportunities ao ON ds.date = ao.date
LEFT JOIN kamino_tvl k ON ds.date = k.date
LEFT JOIN number_of_tokenized_companies ntc ON ds.date = ntc.date
LEFT JOIN cex_aum ca ON ds.date = ca.date
LEFT JOIN defi_tvl dt ON ds.date = dt.date
LEFT JOIN onchain_volume ov ON ds.date = ov.date
WHERE true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
AND ds.date < TO_DATE(SYSDATE())
