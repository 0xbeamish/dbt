# Empirically-verified asymmetries

**Purpose:** the three flagged asymmetries between labels-macro and transfers-macro coverage + their empirical verification. Includes the arbitrum bug ($3.75B fake supply / $6.52B/mo fake transfer volume).

**Source attribution:** Lens 1 (Peter) — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-legacy-archaeology-peter.md` §9 (empirical asymmetry verification). Bug filings: #4567, #4568, #4569.

**Empirical scope:** 30-day window ending 2026-05-05. Read-only queries against `PC_DBT_DB.PROD`.

---

## Headline impact summary

| Asymmetry | Impact tier | Empirical $ | Bug | Suggested fix |
|---|---|---|---|---|
| sei premint-not-in-labels-elif | Minor | $897 fake supply | [#4569](https://github.com/Artemis-xyz/dbt/issues/4569) | Add `'sei'` to elif at `stablecoin_metrics_automatic_labels.sql:31` |
| avalanche premint-in-labels-not-transfers | **LIVE** | $361M/month inflated transfer volume on USDT | [#4568](https://github.com/Artemis-xyz/dbt/issues/4568) | Add `'avalanche'` + `'polygon'` to transfers-macro premint branches |
| polygon premint-in-labels-not-transfers | Dormant (latent) | $0 today (dust + 0 txns) | [#4568](https://github.com/Artemis-xyz/dbt/issues/4568) | Same as avalanche |
| arbitrum bridge-not-in-labels-or-transfers | **MASSIVE** | $3.75B fake supply + $6.52B/month inflated transfer volume on USDC | [#4567](https://github.com/Artemis-xyz/dbt/issues/4567) | Two-macro fix — labels macro + transfers macro |

---

## §1 — Asymmetry 1: sei premint not in labels-macro elif

**Code-level claim:** sei has a populated premint dim (`FACT_SEI_STABLECOIN_PREMINT_ADDRESSES`, 1 row) and is correctly handled in the transfers macro (celo/kaia/aptos/sei/katana/near branch at [`agg_chain_stablecoin_transfers.sql:290-328`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql)). BUT sei is NOT in the labels macro elif at [`stablecoin_metrics_automatic_labels.sql:31`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql):

```sql
{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near') %}
```

No `'sei'`. So sei's premint supply is NOT zeroed; it surfaces in `agg_daily_stablecoin_breakdown_with_labels_silver` as if it were circulating supply.

**Empirical verification.** Contract `0xff12470a969dd362eb6595ffb44c82c959fe9acc`, premint address `0x1414e53bb41ad71aa866ea23d57f805e33316d38`:

| Layer | Result | Reads as |
|---|---|---|
| `FACT_SEI_STABLECOIN_BALANCES` (this address, 30d) | MAX_SUPPLY = $897.54, 38 active days | Real recurring supply at premint |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER` (sei, this address, 30d) | MAX_SUPPLY = $897.54, N_ROWS=37 | **NOT zeroed** — labels macro skipped sei |
| `FACT_SEI_STABLECOIN_TRANSFERS` (this address either side, 30d) | 0 txns | Can't observe transfer tagging (no activity); transfers-macro elif INCLUDES sei so the code path is clear |

**Verdict:** CONFIRMED, MINOR LIVE IMPACT (~$897 fake circulating supply on sei).

**Suggested fix** (single-line, see #4569):

```diff
-{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near') %}
+{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near', 'sei') %}
```

The elif body already references `fact_<chain>_stablecoin_premint_addresses` correctly.

---

## §2 — Asymmetry 2 (avalanche): premint in labels but not in transfers

**Code-level claim:** avalanche IS in the labels-macro elif (so supply IS zeroed) but in the transfers macro it falls into the default-EVM branch with the `{% if chain in ("ethereum") %}` conditional gating premint reference — so avalanche transfers do NOT consume the premint dim despite the dim being populated.

Default-EVM branch reference at [`agg_chain_stablecoin_transfers.sql:381-386`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql):

```sql
from_address = '0x0000000000000000000000000000000000000000'
    or event_name = 'Issue'
    {% if chain in ("ethereum") %}
    or lower(from_address) in (...)
    {% endif %}
as is_mint,
```

`{% if chain in ("ethereum") %}` — not `("ethereum", "avalanche")`.

**Empirical verification.** Contract `0x9702230a8ea53601f5cd2dc00fdbc13d4df4a8c7` (Tether avalanche), premint address `0x5754284f345afc66a98fbb0a0afe71e0f007b949`:

| Layer | Result | Reads as |
|---|---|---|
| `FACT_AVALANCHE_STABLECOIN_BALANCES` (this address, 30d) | MAX_SUPPLY = $1,363,320,712 (~$1.36B), 38 active days | Massive ongoing premint reserve |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER` (avalanche, this address, 30d) | MAX_SUPPLY = $0.00, N_ROWS=3 | **CORRECTLY zeroed** — labels macro fired |
| `FACT_AVALANCHE_STABLECOIN_TRANSFERS` (this address either side, 30d) | 11 txns, GROSS_AMT = $361M, TRANS_VOL = $361M, MINT_TXNS = 0, BURN_TXNS = 0 | **NOT tagged** — transfers macro default-EVM branch ignores premint dim |

**Verdict:** CONFIRMED, LIVE IMPACT (~$361M/month of mint/burn flow on avalanche USDT being counted as regular P2P transfer volume in `fact_avalanche_stablecoin_metrics_all`).

---

## §3 — Asymmetry 2 (polygon): same code-level shape as avalanche, dormant

**Empirical verification.** Contract `0x00000000efe302beaa2b3e6e1b18d08d69a9012a`, premint address `0xa02318f858128c8d2048ef47171249e9b4a0deda`:

| Layer | Result | Reads as |
|---|---|---|
| `FACT_POLYGON_STABLECOIN_BALANCES` (this address, 30d) | MAX_SUPPLY = $0.00026 (dust), 38 active days | Effectively zero supply |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER` (polygon, this address, 30d) | 0 rows | Zeroed AND dropped by downstream `WHERE > 0` filter |
| `FACT_POLYGON_STABLECOIN_TRANSFERS` (this address either side, 30d) | 0 txns | No live tagging surface |

**Verdict:** CONFIRMED at code level; doesn't materialize in current data. Worth fixing for forward correctness — the premint contract may become active.

**Suggested fix (covering avalanche + polygon, see #4568):**

Move avalanche + polygon out of the default-EVM branch by extending the celo/kaia/aptos/sei/katana/near branch at [`agg_chain_stablecoin_transfers.sql:290`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql):

```diff
-{% elif chain in ("celo", "kaia", "aptos", 'sei', 'katana', 'near') %}
+{% elif chain in ("celo", "kaia", "aptos", 'sei', 'katana', 'near', 'avalanche', 'polygon') %}
```

(Polygon uses Flipside `ez_decoded_event_logs` upstream — if that constraint matters, the alternative is to ADD the premint reference within polygon's `{% if chain in ("ethereum") %}` conditional in the default branch, parallel to ETH's pattern.)

---

## §4 — Asymmetry 2 (sui correction)

Sui has a **custom transfers model** at [`models/staging/sui/fact_sui_stablecoin_transfers.sql`](../../../../models/staging/sui/fact_sui_stablecoin_transfers.sql) — NOT a wrapper of `agg_chain_stablecoin_transfers`. The custom model inlines is_mint/is_burn detection using the sui premint dim:

```sql
case
    when lower(to_address) in (
        select distinct (lower(premint_address))
        from {{ ref("fact_sui_stablecoin_premint_addresses") }}
    )
    or from_address = '0x0000000000000000000000000000000000000000000000000000000000000000'
    then TRUE
    else FALSE
end as is_burn
```

So sui transfers ARE correctly tagged from the premint dim despite NOT appearing in any macro elif. Sui is NOT asymmetric on the transfer side. Removing sui from the asymmetry set.

(Sui IS in the labels macro elif, so supply is correctly zeroed. Sui is fully consistent.)

---

## §5 — Asymmetry 3: arbitrum bridge dim — neither labels nor transfers macro consumes it

**Code-level claim:** `FACT_ARBITRUM_STABLECOIN_BRIDGE_ADDRESSES` exists (1 row, Hypercore-bound USDC bridge), but:

- **Labels macro at [`stablecoin_metrics_automatic_labels.sql:12-39`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql):** arbitrum is not in either elif. Default pass-through branch — no zeroing.
- **Transfers macro at [`agg_chain_stablecoin_transfers.sql:329-355`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql):** arbitrum is in the no-dim mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo branch — `is_mint = from_address in ('0x0000000000000000000000000000000000000000')` only. No bridge dim consumed.

Only the **bridge-supply silver** ([`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql:8-9`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql)) consumes the arbitrum bridge dim — and that's a separate consumer that the comparison-view legacy source does NOT read.

**Empirical verification.** Contract `0xaf88d065e77c8cc2239327c5edb3a432268e5831` (USDC arbitrum), bridge address `0x2df1c51e09aecf9cacb7bc98cb1742757f163df7` (Hypercore-bound USDC bridge):

| Layer | Result | Reads as |
|---|---|---|
| `FACT_ARBITRUM_STABLECOIN_BALANCES` (this address, 30d) | MAX_SUPPLY = $3,747,756,581 (~$3.75B), 38 active days | Massive USDC bridge balance |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER` (arbitrum, this address, 30d) | MAX_SUPPLY = $3,747,756,581, N_ROWS=37 | **NOT zeroed** — labels macro doesn't include arbitrum |
| `FACT_ARBITRUM_STABLECOIN_TRANSFERS` (this address either side, 30d) | **308,534 txns**, GROSS_AMT = $6.52B, TRANS_VOL = $6.52B, MINT_TXNS = 0, BURN_TXNS = 0 | **NOT tagged** — mantle/.../arbitrum branch is 0x0-only |
| `AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18_SILVER` (arbitrum, 2026-05-05) | native = $6.42B, not_issued = $0, **bridged = -$2.32B**, net_circ = $4.09B | Bridge-supply silver DOES correctly decompose — separate consumer |

The bridge-supply silver path correctly subtracts $2.32B as "bridged out" — but this corrected view doesn't propagate to the comparison-view legacy source `agg_daily_stablecoin_breakdown_with_labels_silver`.

**Verdict:** CONFIRMED, MASSIVE LIVE IMPACT. **$3.75B inflated circulating supply on arbitrum USDC + $6.52B/month inflated transfer volume on arbitrum USDC.** Largest single asymmetry by dollar impact.

**Suggested fix (two-macro, see #4567):**

1. Extend `stablecoin_metrics_automatic_labels.sql:12-30` ETH/tron elif to include arbitrum + reference `fact_arbitrum_stablecoin_bridge_addresses` (no premint dim for arbitrum, so bridge-only).
2. Move arbitrum out of the no-dim transfers-macro branch (line 329) into its own branch or extend the default ETH-conditional to include arbitrum for bridge-dim references.

---

## §6 — Interpretation for parity-cube fold-in

The deliberate-divergence-from-legacy question:

### Path M — Mirror legacy verbatim

Parity cubes replicate all 4 bugs. Net result: parity matches legacy. Validates "parity ≤ tolerance" for everything that doesn't include these chains/contracts.

Pros: ratifies "parity-verbatim" principle from Chris's reframing.
Cons: parity cubes inherit ~$3.75B fake supply + ~$6.88B/month fake transfer volume across the 3 live asymmetries.

### Path F — Fix at fold-in

Parity cubes include the correct shape (sei + arbitrum in labels elifs; avalanche + polygon + arbitrum in transfers branches; arbitrum bridge in bridge-elif). Net result: parity DIVERGES from legacy by:

- **Supply:** parity ~$3.75B LOWER than legacy (arbitrum USDC bridge zeroed correctly) + ~$897 LOWER (sei premint zeroed) = ~$3.75B lower aggregate
- **Transfer volume:** parity ~$6.88B/month LOWER than legacy ($6.52B from arbitrum + $361M from avalanche)
- **Holder count:** parity 1-row LOWER for each (chain, contract) affected by supply-side fix

Pros: parity is MORE correct than legacy; fold-in is the natural fix-implementation moment; closes Joanna's structural drift findings with a sustainable fix.
Cons: deliberate divergence — requires Chris ratify; potentially confuses operators if they were expecting parity == legacy.

### Path H — Hybrid

File bugs against legacy (already done: #4567, #4568, #4569). Mirror legacy verbatim into parity for the seed fold-in commit. When the legacy bugs land + propagate (some lead time), the parity divergence narrows to 0.

Pros: clean separation of concerns; legacy-side fix follows legacy-side review; parity-side fold-in stays parity-verbatim.
Cons: temporary period where both legacy AND parity carry the bug; ~$3.75B supply + $6.88B/month transfer-volume miscount in BOTH surfaces until legacy lands.

Surfaced in [`../synthesis/open_questions.md`](../synthesis/open_questions.md) for the cross-fleet synthesis dispatch.

---

## §7 — Recommended parity-cube spec (Path F, if Chris ratifies)

1. Include `'sei'` in the labels-macro premint elif list.
2. Include `'arbitrum'` in BOTH the labels-macro premint+bridge elif list AND the transfers-macro bridge-using branch (or its own bridge-coverage branch).
3. Include `'avalanche'` + `'polygon'` in the transfers-macro premint branches.
4. Continue to apply the BSC-USD1 hardcoded exemption.
5. Keep ETH/tron + the 10-chain premint-only group as full-coverage templates.
6. Bridge-supply silver path is a separate Phase 3 cube target — not part of immediate fold-in.

---

## Cross-references

- Methodology overview: [`overview.md`](overview.md)
- Per-chain coverage matrix: [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md)
- Supply-side path: [`supply_zeroing.md`](supply_zeroing.md)
- Transfer-side path: [`transfer_tagging.md`](transfer_tagging.md)
- Bug filings:
  - [#4567 — arbitrum bridge dim missing from both macros](https://github.com/Artemis-xyz/dbt/issues/4567)
  - [#4568 — avalanche + polygon premint missing from transfers macro](https://github.com/Artemis-xyz/dbt/issues/4568)
  - [#4569 — sei premint missing from labels macro elif](https://github.com/Artemis-xyz/dbt/issues/4569)
- Open questions for synthesis: [`../synthesis/open_questions.md`](../synthesis/open_questions.md)
