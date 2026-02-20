# Executive Summary: Bloomberg USDT Article & Artemis Data

**Date:** 2026-02-20 | **For:** Tether Meeting | **Prepared by:** Chris Rogers

---

## The Article

Bloomberg published **"Tether's USDT Set for Biggest Monthly Retreat Since FTX Collapse"** on Feb 20, 2026, citing Artemis as the data source. Key claims attributed to our data:

- USDT supply fell ~$1.5B in February (from ~$185.2B to ~$183.7B)
- USDT peaked just shy of $187B in early January
- USDC rose to $75.7B, up nearly 5%
- Total stablecoin market advanced to ~$305B

## Our Data Is Accurate

We have verified every number against production tables. All claims check out:

| Claim | Our Data | Verified? |
|-------|----------|-----------|
| USDT -$1.5B | -$1.50B (-0.81%) | Yes |
| ETH USDT -$3.0B | -$3.02B (-3.60%) | Yes |
| Peak ~$187B | $186.84B (Jan 5) | Yes |
| USDC +~5% | +4.91% | Yes |
| Burns $8.55B / Mints $5.60B | Exact match | Yes |

**These are the same production tables that power our public frontend at artemisanalytics.xyz**, accessible to anyone. The underlying data is derived from on-chain activity across Ethereum, Tron, and other public blockchains.

## What Tether Can Verify in Their Databricks Share

We validated that Tether's Iceberg tables match our production tables exactly. On Feb 19:

- **All 19 chains show $0 difference** between our frontend, the Snowflake gold tables, and the Iceberg tables Tether sees in Databricks
- Tether's `symbol_chain` table can confirm USDT total supply and per-chain breakdown (Claims 1, 2, 7)
- The supply decline is visible and consistent across all three data surfaces

Tether's Databricks share does **not** contain transfer-level data (burns/mints, tx hashes), so Claims 3-6 are not currently available in the delivery tables.

## Known Pipeline Issue

We identified a regression in the **bridge supply** table (the one showing native/bridged/not_issued breakdowns) that has been producing incorrect component values since early February. Philip was already aware of this issue and we had been actively working with him to address it when the Bloomberg article landed. Key points:

- **`net_circulation_usd` was approximately correct** throughout (errors in components canceled out)
- The fix (PR #3083) has been deployed; Snowflake tables are corrected
- **Databricks Iceberg tables still need a backfill** for Feb 1-15 data to reflect the fix
- We are executing that backfill and Tether should see corrected data shortly

## Key Talking Points

1. **The data is accurate.** Every number sent to Bloomberg ties back to the same production tables that power our public frontend at artemis.xyz.

2. **We did not editorialize.** Bloomberg's framing ("biggest retreat since FTX collapse") is their editorial characterization, not our language.

3. **The bridge supply table issue was already known** — Philip was aware and we were actively working on the fix before the article. The fix is now deployed.

4. **USDT remains dominant.** Despite the $1.5B decline, USDT still holds ~$184B in circulating supply — by far the largest stablecoin.

5. **We are continuing to investigate** any deltas between Tether's Databricks delivery tables and the production tables that feed our frontend, to ensure Tether always has full parity with what we publish.

---

*Full technical documentation available in `USDT_bloomberg_data_point_verification.md` with SQL proof queries and results.*
