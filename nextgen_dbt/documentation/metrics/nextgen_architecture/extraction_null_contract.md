---
title: amount_raw NULL extraction contract
description: Why fact_evm_token_transfers intentionally emits rows with NULL amount_raw; how downstream consumers must filter; the legacy-vs-nextgen architectural divergence in where the filter lives.
audience: Engineers authoring or modifying any model that reads amount_raw from fact_evm_token_transfers; reviewers triaging not_null test failures on downstream balance/supply surfaces.
last_updated: 2026-05-22
---

# `amount_raw` NULL extraction contract

## §1 — The contract in one paragraph

`fact_evm_token_transfers.amount_raw` is **intentionally nullable**. The token-transfer extraction config (`nextgen_dbt/macros/config/token_transfer_extraction_config.sql`, the `NULL amount_raw:` comment block) emits rows where `try_to_number(decoded_log:"value"::string)` overflows the `NUMBER(38,0)` cap — typically contracts whose `value` field consistently emits scientific-notation strings or values exceeding 38-digit precision. These rows are kept in the unified fact table for **observability** so the upstream tripwire `test_token_transfers_extraction_coverage` can monitor the NULL rate. **Any downstream consumer that does arithmetic on `amount_raw` (or derives flow / balance / supply columns from it) MUST filter `amount_raw IS NOT NULL` at the source CTE.** This is contract enforcement, not a defensive bandaid: the upstream is by-design and downstream filtering IS what the contract requires.

## §2 — Why NULL, not COALESCE-to-0

`COALESCE(amount_raw, 0)` is the WRONG fix and must be rejected wherever it appears:

- A NULL row represents a **real on-chain transfer event** that the extraction layer could not parse the amount for. The event itself happened — only the numeric magnitude is unrepresentable in `NUMBER(38,0)`.
- Substituting `0` invents a zero-value transfer that didn't happen. This biases `transfer_count` (which would count the row as `1`), biases `unique_senders`/`unique_receivers` (which would include the address as if it transacted in zero-amount terms), and creates a phantom "deposit" in cumulative balance windows that subsequently zero-flows.
- Suppressing the NULL also defeats the upstream observability signal: if all downstream consumers coalesce, the `extraction_coverage` test loses its ability to discriminate "low NULL rate, healthy extraction" from "high NULL rate, extraction regression" — because the rate is no longer visible at any downstream surface.

Filtering excludes unparseable rows from arithmetic while preserving the upstream observability signal. The filter is the **architecturally correct** path; coalesce is a contract violation.

## §3 — Legacy comparison

| Layer | Legacy (per-chain) | Nextgen (unified) |
|---|---|---|
| **Source CTE feeding balance derivation** | `fact_<chain>_address_credits` + `fact_<chain>_address_debits` (per-chain derived tables) | `fact_evm_token_transfers` (unified cross-chain fact) read directly |
| **Where the NULL-handling filter lives** | `macros/address_balances/evm_address_credits.sql` + `evm_address_debits.sql` — `where ... and amount_raw > 0` at the per-chain credit/debit derivation layer | `nextgen_dbt/models/core/evm/fact_evm_address_balances.sql` `source_transfers` CTE — `where ... and amount_raw is not null` at the unified-fact consumption layer |
| **Filter strictness** | `amount_raw > 0` — also excludes zero-amount transfers (rare but legitimate, e.g., debugging Transfer events emitted by some contracts) | `amount_raw IS NOT NULL` — minimal filter; preserves zero-amount transfers as valid extraction |
| **Architectural layer** | Per-chain derivation (one filter per chain × 2 macros = 2 × N total touch-points if applied uniformly) | Unified-fact consumption (one filter at the single canonical entry point) |

**Convention parity**: legacy and nextgen ALIGN on the principle — filter unparseable extraction at the earliest derivation layer that touches `amount_raw`. They DIVERGE on:

1. **Strictness** — legacy is stricter (`> 0`); nextgen retains zero-amount (`IS NOT NULL` only). The legacy strictness predates the documented extraction contract and pre-existed as a "transfers we care about" heuristic; the nextgen `IS NOT NULL` filter implements the documented contract minimally. Either is internally consistent; the choice is a semantic call about whether zero-amount transfers count.
2. **Layer placement** — legacy places the filter at the derivation-step macro (one layer below the consumer); nextgen places it at the consumer's source CTE (zero layers below the consumer). Both are "at the earliest derivation layer that touches amount_raw" — the structural shape just differs because nextgen consolidated the credit/debit derivation into the unified fact's source CTE rather than maintaining separate per-chain intermediate models.

The divergence is NOT a parity bug — it's a deliberate architectural simplification in nextgen (fewer intermediate models; filter centralized at the consumer rather than scattered across N per-chain macros).

## §4 — When the filter fires, what gets dropped

NULL `amount_raw` rows represent:

- **Real on-chain transfer events** (the `Transfer` topic_0 was emitted by an ERC20-compatible contract)
- **With unparseable numeric value** (the `value` topic_data overflowed `NUMBER(38,0)` cap when `try_to_number` attempted the cast)

Empirically — **snapshot evidence as of the `last_updated` date in frontmatter; re-probe before treating as canonical**:

- **Aggregate NULL rate**: <0.001% (e.g., ~6.9K NULLs / ~907M rows in a representative 7-day window). Steady-state, well within the `extraction_coverage` test's tolerance band. *The shape of the rule — "very low rate, contract-concentrated" — is what's load-bearing; the exact numbers will drift.*
- **Concentration pattern**: NULL rows cluster on a small set of "always-overflows" contracts. A handful of contracts typically account for the bulk of NULLs across the fact; each is 100% NULL within its own rows (i.e., every transfer on the contract overflows). This is the canonical signature of a contract whose `value` field consistently emits scientific notation or precision-exceeding integers.
- **No new-chain anomaly observed at the snapshot** — high-volume chains (bsc, base, ethereum, hyperevm) show the bulk of the count; lower-volume chains report zero or near-zero. The distribution is volume-proportional, as expected from an extraction-cap phenomenon rather than a chain-specific regression.

When the filter fires, these rows are excluded from:

- **`daily_net_flow_raw`** — `SUM(flow_raw)` over a `(chain, address, contract, day)` group. Without the filter, a group whose only transfers are all NULL-amount would yield NULL daily flow, which then cascades.
- **`balance_raw`** — the cumulative window `SUM(daily_net_flow_raw)` partitioned by `(chain, address, contract)` ordered by date. A NULL in `daily_net_flow_raw` propagates through every subsequent row in the window via `NULL + numeric = NULL`. This is how a small upstream NULL rate at a few contracts magnified into the test failures on `not_null_fact_evm_address_balances_balance_raw` (FAIL counts in the thousands, dominated by cumulative-window propagation, not raw NULL counts).
- **`unique_senders` / `unique_receivers`** — distinct-address counts at the day grain. Excluded addresses are those that had ONLY unparseable transfers for the day; they're effectively invisible to that day's balance accounting.
- **Component-decomposition supply paths** — `bridged_supply_*`, `treasury_supply_*`, etc. — any path that reads from filtered `fact_evm_address_balances` downstream is automatically protected once the source-CTE filter is in place.

**Consumer-facing impact**: the filtered universe under-counts balance accounting by the NULL-row volume (sub-0.001% aggregate at last snapshot, concentrated on a small contract set). The trade-off is correct vs phantom-zero. The contract documents this as the intended trade-off.

## §5 — Where to place the filter (rule for new code)

When authoring any model that reads `amount_raw` (or its `_native`/`_usd` derivatives) from `fact_evm_token_transfers`:

1. **Filter at the source CTE.** Apply `where amount_raw is not null` (or stricter, per consumer semantic) at the earliest point that pulls from `fact_evm_token_transfers`. Do not delay to later CTEs — the principle is "block at entry, not at exit."
2. **Cite the contract in an inline comment.** Cross-reference the `NULL amount_raw:` comment block in `macros/config/token_transfer_extraction_config.sql` so future readers don't mistake the filter for a defensive bandaid and try to "simplify" it away.
3. **Do NOT use `COALESCE(amount_raw, 0)`.** Reject the pattern on review per §2. It is a contract violation regardless of how localized the substitution looks.
4. **Consumer derivatives** — if the consumer reads `amount_usd` (priced) or `amount_native` (decimalized) instead of raw, the upstream pricing/decimal-resolution layer (`vw_evm_token_transfers_labeled`, `vw_evm_token_transfers_enriched`) may have already null-handled. Verify by inspecting the view body; if the view passes NULL through, the consumer still needs to filter.

## §6 — Audit hook for "is this consumer compliant?"

A `grep amount_raw` sweep across `nextgen_dbt/models/` periodically surfaces all consumers. Each non-source-of-truth occurrence should be accompanied by an `IS NOT NULL` filter (or stricter) at the CTE that first reads from `fact_evm_token_transfers`. The sweep is cheap and worth running whenever a new downstream consumer of `amount_raw` lands or whenever the `extraction_coverage` test surfaces a rate change worth investigating.

## §7 — Cross-references

- **Upstream contract**: [`macros/config/token_transfer_extraction_config.sql`](../../../macros/config/token_transfer_extraction_config.sql) — `NULL amount_raw:` comment block at the top of the file
- **Upstream observability test**: `test_token_transfers_extraction_coverage` — monitors NULL rate against tolerance band
- **Canonical filtered consumer**: [`models/core/evm/fact_evm_address_balances.sql`](../../../models/core/evm/fact_evm_address_balances.sql) `source_transfers` CTE
- **Legacy analog (filter-at-derivation)**: [`macros/address_balances/evm_address_credits.sql`](../../../../macros/address_balances/evm_address_credits.sql) + [`evm_address_debits.sql`](../../../../macros/address_balances/evm_address_debits.sql) — `where ... and amount_raw > 0`
- **2026-05-24 incident postmortem** (precedence bug that neutered the consumer-side filter — read for the operational mechanism that made the contract violation visible): [`legacy_methodology/extraction_null_contract.md`](../legacy_methodology/extraction_null_contract.md)
- **Pricing waterfall** (where the `else 1` proxy handles unpriced-but-extracted rows): [`legacy_methodology/pricing_waterfall.md`](../legacy_methodology/pricing_waterfall.md)
