# Per-chain coverage matrix

**Purpose:** cross-cutting view of which chains use premint / bridge dim tables in which macros. Authoritative inventory for the cross-chain rollout.

**Source attribution:** Lens 1 (Peter) — per-chain coverage findings.

---

## §1 — Six-column matrix

| Chain | premint dim? | bridge dim? | labels macro zeros premint? | labels macro zeros bridge? | transfers macro uses premint? | transfers macro uses bridge? |
|---|---|---|---|---|---|---|
| ethereum | YES (17) | YES (9) | YES | YES | YES | YES |
| tron | YES (1) | YES (1) | YES | YES | YES | YES |
| arbitrum | — | YES (1) | — | **NO** ⚠ | NO (default `0x0`-only branch) | **NO** ⚠ |
| solana | YES (18) | — | YES | — | YES (3-case branch) | — |
| polygon | YES (1) | — | YES | — | **NO** ⚠ (default branch, no premint reference) | — |
| celo | YES (1) | — | YES | — | YES (celo/kaia/aptos/sei/katana/near branch) | — |
| kaia | YES (1) | — | YES | — | YES | — |
| aptos | YES (1) | — | YES | — | YES | — |
| katana | YES (3) | — | YES | — | YES | — |
| near | YES (1) | — | YES | — | YES | — |
| avalanche | YES (1) | — | YES | — | **NO** ⚠ (default branch, no premint reference) | — |
| sui | YES (2) | — | YES | — | YES (custom transfers model, not macro) | — |
| ton | YES (1) | — | YES | — | YES (ton branch) | — |
| sei | YES (1) | — | **NO** ⚠ (sei not in elif list at `stablecoin_metrics_automatic_labels.sql:31`) | — | YES (celo/kaia/aptos/sei/katana/near branch) | — |
| mantle | — | — | — | — | NO (default `0x0`-only EVM branch) | — |
| sonic, hyperevm, linea, plasma, monad, tempo | — | — | — | — | NO (default `0x0`-only EVM branch) | — |
| ripple, stellar | — | — | — | — | NO (event-type-based mint detection) | — |
| provenance | (empty, 0 rows) | (empty, 0 rows) | NO | NO | NO | NO |

**⚠ rows = asymmetries** — see [`asymmetries_verified.md`](asymmetries_verified.md) for empirical $ impact:

1. **sei premint in transfers but not in labels** — $897 fake supply.
2. **avalanche premint in labels but not in transfers** — $361M/month inflated transfer volume on USDT (live).
3. **polygon premint in labels but not in transfers** — dormant (premint address holds dust, 0 transfers).
4. **arbitrum bridge in neither labels nor transfers** — $3.75B fake supply + $6.52B/month inflated transfer volume on USDC. **Biggest impact.**

Sui's "YES (custom transfers model)" notation reflects its [`models/staging/sui/fact_sui_stablecoin_transfers.sql`](../../../../models/staging/sui/fact_sui_stablecoin_transfers.sql) being a custom-authored model NOT a macro wrapper. Functionally equivalent coverage; no asymmetry.

---

## §2 — Bridge-supply silver chain set definitions

The bridge-supply decomposition silver model contains its own per-chain set definitions that serve as the most-authoritative "which chains participate in which mechanic" inventory. From [`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql:8-11`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql):

```jinja
{% set premint_chains = ['aptos', 'avalanche', 'celo', 'ethereum', 'kaia', 'polygon', 'solana', 'sui', 'ton', 'tron', 'katana', 'near'] %}
{% set bridge_chains = ['ethereum', 'tron', 'arbitrum'] %}
{% set zeroed_bridge_chains = ['ethereum', 'tron'] %}
{% set premint_only_chains = ['aptos', 'avalanche', 'celo', 'kaia', 'polygon', 'solana', 'sui', 'ton', 'katana', 'near'] %}
```

Interpretation:

- **`premint_chains`** (12) — chains with `fact_<chain>_stablecoin_premint_addresses` populated. Note: this set DOES NOT include sei (despite sei having a populated premint dim per Joanna's inventory + my empirical verification). That's a third inconsistency on top of the labels-macro elif gap.
- **`bridge_chains`** (3) — chains with `fact_<chain>_stablecoin_bridge_addresses` populated.
- **`zeroed_bridge_chains`** (2) — chains where the labels macro DOES zero both bridge + premint via the ETH/tron branch.
- **`premint_only_chains`** (10) — chains where the labels macro zeros premint only.

Note: arbitrum IS in `bridge_chains` (so the bridge-supply silver uses its bridge dim) but is NOT in `zeroed_bridge_chains` — confirming Lens 1 asymmetry #3 (arbitrum's bridge is consumed by the bridge-decomposition silver but never zeroed in the canonical labels/transfers macros).

---

## §3 — Pattern groups for parity-cube rollout planning

| Group | Chains | Premint dim | Bridge dim | Both macros consume? | Comment |
|---|---|---|---|---|---|
| Full-coverage template | ethereum, tron | YES | YES | YES | Use as the canonical fold-in shape for parity cubes. |
| Premint-only with macro coverage | celo, kaia, aptos, katana, near, sui (custom model), solana, ton | YES | — | premint-side YES, transfers-side YES | Standard premint pattern — fold-in mirrors verbatim. |
| Premint-only with labels-only coverage | avalanche, polygon | YES | — | labels YES, transfers NO ⚠ | **Asymmetry #2.** Fold-in decision: mirror legacy bug OR fix at fold-in. |
| Premint-only with transfers-only coverage | sei | YES | — | labels NO ⚠, transfers YES | **Asymmetry #1.** Fold-in decision: mirror legacy bug OR fix at fold-in. |
| Bridge-only with neither macro coverage | arbitrum | — | YES | NO ⚠ | **Asymmetry #3 — biggest impact.** Bridge-supply silver reads it but labels + transfers don't. |
| No dim — pure `0x0` mint detection | bsc, base, optimism, mantle, sonic, hyperevm, linea, plasma, monad, tempo | — | — | — | No fold-in change needed for these — no legacy methodology to mirror. Confirm against Bolton's schema audit before scoping work. |
| Non-EVM event-based | ripple, stellar | — | — | — | Different mint-detection shape — separate fold-in track for these chains. |
| Empty dim | provenance | (empty) | (empty) | — | Dim tables exist but unpopulated. Forward-coverage candidate. |

---

## §4 — How the consumer set picks chains

Cross-chain union (the published legacy comparison-view source) at [`agg_daily_stablecoin_breakdown_with_labels_silver.sql:35`](../../../../models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql):

```jinja
{% set chain_list = ['arbitrum', 'avalanche', 'base', 'bsc', 'celo', 'ethereum', 'mantle', 'optimism', 'polygon', 'solana', 'sui', 'ton', 'tron', 'sonic', 'kaia', 'aptos', 'ripple', 'stellar', 'sei', 'hyperevm', 'katana', 'linea', 'plasma', 'near', 'monad', 'tempo', 'provenance'] %}
```

27 chains in scope for the published supply silver (provenance was added since the original Phase 2 audit). **Includes the chains with dim tables PLUS additional EVM chains without dim tables** (relying on the per-chain `ez_<chain>_stablecoin_metrics_by_address_with_labels.sql` to produce the right shape via the labels macro's pass-through branch).

Note: `tempo` now has a `fact_tempo_stablecoin_premint_addresses.sql` file in `models/staging/tempo/`, even though the transfers-tagging macro (`agg_chain_stablecoin_transfers.sql:329-355` no-dim branch) still treats tempo as a no-dim chain. This is a fourth asymmetry pattern (premint dim file committed but not yet consumed by the transfers macro) — analogous to avalanche/polygon's labels-only-zeroing asymmetry.

`provenance` is in the chain_list but has NO premint or bridge dim SQL files committed in `models/staging/provenance/` — its branch in both labels and transfers macros is the default pass-through.

The chain_list above is broader than the `premint_chains` set in §2 — meaning the published comparison-view source supports chains beyond the dim-table-having ones. The fold-in scope should match this broader chain_list, not the narrower premint_chains set.

---

## Cross-references

- Methodology overview: [`overview.md`](overview.md)
- Supply-side path: [`supply_zeroing.md`](supply_zeroing.md)
- Transfer-side path: [`transfer_tagging.md`](transfer_tagging.md)
- Asymmetries: [`asymmetries_verified.md`](asymmetries_verified.md)
- Per-chain dim-table refs: [`../dim_tables_by_chain/`](../dim_tables_by_chain/)
- Bridge-supply silver (chain-set source of truth): [`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql)
- Cross-chain inventory (Joanna): [`../cross_chain_anchor/chain_inventory.md`](../cross_chain_anchor/chain_inventory.md)
