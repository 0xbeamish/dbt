# crvUSD/eth — new finding: +4.30 % mean drift / +76 % max

**Purpose:** the crvUSD/eth drift finding — 15 premint addresses (Curve LLAMMA controllers) driving structural positive drift parallel to USDe's pattern. **Previously unidentified** until Lens 3 (Joanna 2026-05-14).

**Status:** DONE this PR (Lens 3 — Joanna).

**Source doc:** `~/farm-artemis-data/lumbergh/planning/2026-05-14-cross-chain-premint-bridge-audit-joanna.md` §4 "crvUSD on ETH".

---

## Headline

**crvUSD/eth has +4.30 % mean / +76 % max drift driven by 15 premint addresses.** Each premint address is almost certainly a Curve LLAMMA controller (Curve's lending markets each have their own controller minting/burning crvUSD as collateral positions open/close). Same root cause as USDe; possibly the biggest single non-USDe drift on ETH. 29/29 sign-flip days positive — parity counts these controller-mediated flows that legacy zeros via the premint dim join.

## Daily breakdown — top 6 drift days (29 complete days, excluding 2026-05-12 partial)

| date | legacy ($) | parity_no_mb ($) | diff ($) | rel_diff |
|---|---:|---:|---:|---:|
| **2026-04-25** | 23,807,009 | 99,344,276 | +75,537,267 | **+76.04 %** ⚠ |
| 2026-04-16 | 648,903,123 | 737,832,809 | +88,929,686 | +12.05 % |
| 2026-05-10 | 529,684,275 | 579,301,257 | +49,616,982 | +8.56 % |
| 2026-04-24 | 1,063,159,088 | 1,111,771,977 | +48,612,889 | +4.37 % |
| 2026-04-18 | 1,987,713,717 | 2,067,784,012 | +80,070,294 | +3.87 % |
| 2026-04-26 | 1,045,417,151 | 1,083,257,131 | +37,839,980 | +3.49 % |

## The 2026-04-25 outlier — single-day +76 %

On 2026-04-25 legacy reports $23.81M while parity reports $99.34M — parity is 4.17× legacy. Most likely cause: one specific Curve lending market (controller) had unusual mint/burn activity that drove $75.5M of through-controller flow. Legacy zeros every transfer involving a controller address (via the premint dim join); parity counts it as a regular `contract_to_contract` transfer.

Worth a 5-min Curve-side check from Peter to confirm the controller identity — the 15 premint addresses in `FACT_ETHEREUM_STABLECOIN_PREMINT_ADDRESSES` for contract `0xf939e0a03fb07f59a73314e73794be0e57ac1b4e` correspond 1-to-1 with Curve LLAMMA markets; identifying which controller had the spike would confirm the mechanism. Not load-bearing for the lens conclusion — but useful confirmation for any consumer building Curve-protocol-specific dashboards on top of these metrics.

## Snowflake query

```sql
SELECT date::STRING AS block_date, SUM(stablecoin_transfer_volume) AS legacy_vol
FROM PC_DBT_DB.PROD.FACT_ETHEREUM_STABLECOIN_METRICS_ALL
WHERE date BETWEEN '2026-04-13' AND '2026-05-12'
  AND LOWER(contract_address) = '0xf939e0a03fb07f59a73314e73794be0e57ac1b4e'  -- crvUSD
GROUP BY 1;
```

Parity-side mirror query swaps source to `CORE.METRICS.PARITY_DAILY_EVM_TOKEN_TRANSFER_METRICS` with `chain='ethereum'` filter — see [`drift_correlation.md`](drift_correlation.md) for the join shape.

## Why this is structurally parallel to USDe

Both USDe and crvUSD are **protocol-mint stablecoins** (vs Tether/Circle-style fiat-backed stablecoins which mint via canonical `from=0x0` events):

- **USDe** mints/redeems via a single MintingV2 contract (`0x5d3a1Ff…ef34`) — all mints flow through one contract, every mint is a regular Transfer event from the contract to a user.
- **crvUSD** mints/burns via per-market LLAMMA controller contracts (15 of them) — when a Curve user opens a collateral position, the relevant market's controller mints crvUSD to the user. When the position closes, controller burns. Every mint/burn is a regular Transfer from/to a controller.

In both cases the underlying ERC20 event is identical (`Transfer` from a non-zero address). Nextgen's `from = 0x0` canonical mint rule misses both; legacy's `from ∈ premint_addresses` rule catches both. **Same root cause; same fix shape** (extend `gold_protocol_contracts` with `is_premint_address` SCD2 flag → consume in labeled view).

Future protocol-mint stablecoins (GHO, sUSDe-style staked variants, etc.) will exhibit the same pattern. crvUSD is the second instance of this pattern after USDe — generalization confirmed.

## File-of-record links

- Legacy premint dim: [`../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_premint_addresses.sql) — contract `0xf939e0a03fb07f59a73314e73794be0e57ac1b4e` (crvUSD) row count: 15 premint addresses.
- Legacy macro that joins it: [`../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql) lines 382-395 (ETH branch).

## Cross-references

- Drift correlation overview: [`drift_correlation.md`](drift_correlation.md)
- USDT outlier siblings (same root cause via bridge dim): [`usdt_outlier_explanation.md`](usdt_outlier_explanation.md)
- USDe row-level trace (anchor case): `~/farm-artemis-data/lumbergh/planning/2026-05-13-usde-rowlevel-trace-joanna.md`
- Ethereum dim-table refs: [`../dim_tables_by_chain/ethereum.md`](../dim_tables_by_chain/ethereum.md)
- Nextgen Ethena misclassification (sibling for USDe): [`../nextgen_architecture/ethena_mintingv2_misclassification.md`](../nextgen_architecture/ethena_mintingv2_misclassification.md)
