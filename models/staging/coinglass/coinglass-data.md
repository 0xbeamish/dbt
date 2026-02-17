# Coinglass ETF Data

## API Endpoints & Landing Tables

All data is extracted via Modal (`modal-coinglass/pipelines/coinglass_etf.py`) and written to `LANDING_DATABASE.PROD_LANDING` as raw JSON.

| Endpoint | Assets | Landing Table | Description |
|----------|--------|---------------|-------------|
| `/api/etf/{asset}/flow-history` | BTC, ETH, SOL, XRP | `RAW_COINGLASS_{ASSET}_ETF_FLOW_HISTORY` | Daily flows per ticker (investor inflows/outflows) |
| `/api/etf/{asset}/history?ticker=X` | BTC only | `RAW_COINGLASS_{ASSET}_ETF_HISTORY_BY_ISSUER` | Per-issuer holdings, net assets, premium/discount |
| `/api/etf/{asset}/price/history?ticker=X` | BTC only | `RAW_COINGLASS_{ASSET}_ETF_PRICE_HISTORY` | Daily OHLCV per ticker |
| `/api/etf/{asset}/list` | BTC, ETH | `RAW_COINGLASS_{ASSET}_ETF_LIST` | Snapshot of current ETF metadata |
| `/api/etf/{asset}/net-assets/history` | BTC, ETH | `RAW_COINGLASS_{ASSET}_ETF_NET_ASSETS_HISTORY` | Aggregate net assets over time |

## Data Limitations

- **Volume data is Bitcoin-only.** The `/price/history` endpoint returns empty arrays for all Ethereum tickers and is not available for Solana/XRP. Volume in the landing table is in shares; we compute `volume_usd = volume_shares * close` in the fact table.
- **History-by-issuer is Bitcoin-only.** The `/history` endpoint returns 404 for Ethereum tickers and is unavailable for Solana/XRP. This means `etf_premium_discount_to_nav` and issuer-reported `holdings_native`/`net_assets_usd` are only available for Bitcoin.
- **Premium/discount outliers.** Some tickers (e.g. BETH, BITO) report `premium_discount_percent = -100.0`, which is mathematically impossible (would imply the ETF trades at $0). These are data quality issues from delisted or converted funds.
- **Flow history is the only universal endpoint.** All 4 assets have flow history, making it the backbone of the pipeline.

## Key Design Decisions

### Flows vs. net_assets_change

`etf_flows` always comes from the `/flow-history` endpoint because it represents pure investor inflows/outflows. The `/history` endpoint's `net_assets_change_24h_usd` includes price appreciation and is NOT the same as flows. This distinction is critical for accurate flow analysis.

### AUM calculation

AUM uses a waterfall approach:
1. **Trading days with history-by-issuer data (Bitcoin):** Use `net_assets_usd` directly (issuer-reported)
2. **Trading days with flow data only:** Use `cumulative_holdings_native * price_usd`
3. **Non-trading days:** Forward-fill native holdings from last trading day, multiply by current day's price

### Forward-fill strategy

Point-in-time metrics (`etf_aum_native`, `etf_premium_discount_to_nav`) are forward-filled on weekends/holidays using the last known value. Flow metrics (`etf_flows`, `etf_spot_volume`) are NOT forward-filled — NULL means no trading occurred.

### Premium/discount unit conversion

The API returns premium/discount as a percentage (e.g. `0.04` = 0.04%). We convert to decimal form by dividing by 100, so `0.04%` becomes `0.0004`.

## Seeds

| Seed | Purpose |
|------|---------|
| `seed_coinglass_to_coingecko_asset_map` | Maps Coinglass asset names (`bitcoin`, `ethereum`, `solana`, `xrp`) to CoinGecko IDs for price joins. Without this, the agg model would need hardcoded CASE statements for each asset. |
| `seed_etf_starting_balances` | Initial ETF holdings balances for computing cumulative flows from the flow-history endpoint, which only provides daily deltas. |
| `seed_solana_etf_historical_flows` | Manual backfill of early Solana ETF flow data that predates Coinglass coverage. |

## Model Lineage

```
Landing Tables (raw JSON)
    ↓
Fact Tables (parse JSON, deduplicate)
  - fact_coinglass_etf_flow_history        (all 4 assets)
  - fact_coinglass_etf_history_by_issuer   (BTC only)
  - fact_coinglass_etf_price_history       (BTC only)
    ↓
Aggregation View
  - agg_coinglass_etf_metrics_by_ticker    (blends all sources, forward-fills, calculates AUM)
    ↓
ez Views (by_etf dimensional)              ez_metrics (protocol-level)
  - ez_bitcoin_metrics_by_etf               - ez_bitcoin_metrics
  - ez_ethereum_metrics_by_etf              - ez_ethereum_metrics
  - ez_solana_metrics_by_etf                - ez_solana_metrics
  - ez_ripple_metrics_by_etf                - ez_ripple_metrics
```

## Onchain vs. Coinglass ETF Data

There are two independent ETF data sources:

- **Onchain (legacy):** Tracks real transactions to/from known ETF wallet addresses. Available for Bitcoin and Ethereum only. Exposed as `onchain_etf_flow_*` and `onchain_cumulative_etf_flow_*` in `ez_*_metrics`. The legacy `ez_bitcoin_etf_metrics` and `ez_ethereum_etf_metrics` views (in `bitcoin.core` / `ethereum.core`) break this data down by issuer.
- **Coinglass (API):** Issuer-reported flows, AUM, volume, and premium/discount. Available for all 4 assets. Exposed as `etf_flows`, `etf_aum`, `etf_spot_volume`, `etf_premium_discount_to_nav` in `ez_*_metrics`, with per-ticker breakdowns in `ez_*_metrics_by_etf`.
