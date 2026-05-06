# CoinGecko Token Contracts — CLAUDE.md

## Critical: DO NOT full refresh the RAW layer

The RAW model (`raw_chain_contract_addresses_coingecko`) parses 2.8M+ rows of CoinGecko JSON metadata. A full refresh drops and recreates this table, requiring a complete re-parse that takes a very long time.

**NEVER pass `--vars '{"allow_full_refresh_coingecko": true}'` when running `+daily_token_prices_by_chain` or any upstream model.** The `+` selector pulls in the RAW layer, and the var unlocks full refresh protection on it.

## Safe patterns for pricing pipeline updates

### Adding entries to the seed (most common)

After editing `dim_chain_contract_addresses_seed.csv`:

```bash
# 1. Load the seed
dbt seed -s dim_chain_contract_addresses_seed

# 2. Run ONLY from bronze onward (skips RAW, which doesn't need rebuilding for seed changes)
dbt run -s bronze_chain_contract_addresses_seed silver_chain_contract_addresses_map coingecko_contract_metadata daily_token_prices_by_chain
```

The seed feeds into bronze directly — the RAW CoinGecko model is a separate source and does NOT need rebuilding when the seed changes.

### Running the full pricing pipeline incrementally

```bash
# Safe: no --full-refresh, RAW processes only new data
dbt run -s +daily_token_prices_by_chain
```

### If you truly need to full-refresh (rare)

Only needed if the RAW table is corrupted or schema changed:

```bash
# Explicit and intentional — never do this casually
dbt run -s raw_chain_contract_addresses_coingecko --full-refresh --vars '{"allow_full_refresh_coingecko": true}'
```

## Pipeline structure

```
RAW: raw_chain_contract_addresses_coingecko (2.8M JSON rows — EXPENSIVE, protected)
RAW: raw_chain_contract_addresses_seed (148 rows — cheap, from CSV seed)
  ↓
BRONZE: bronze_chain_contract_addresses_coingecko + bronze_chain_contract_addresses_seed
  ↓
SILVER: silver_chain_contract_addresses_map (UNION + dedup, ~26K rows)
  ↓
GOLD: coingecko_contract_metadata (view)
  ↓
Used by: silver_coingecko_token_unified_by_chain → daily_token_prices_by_chain (legacy / B path; still in service for parity-cube-B surface)

Cube-feed path (post-PR #4236): the four enriched views
(`vw_evm_token_transfers_enriched`, `vw_evm_address_balances_enriched`,
`vw_svm_stablecoin_token_transfers_enriched`,
`vw_svm_stablecoin_address_balances_enriched`) LEFT JOIN
`vw_coingecko_daily_token_observations_by_chain` (C path) for `price_usd` /
`token_symbol`. See `coingecko_token_prices/CLAUDE.md` for the full C-path
narrative (silver `delete+insert`, correction bridge, T+1 date shift).
```
