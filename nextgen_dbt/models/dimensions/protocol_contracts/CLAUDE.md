# Protocol Contracts — CLAUDE.md

Convention guidance for the `protocol_contracts` dimension and its junction crosswalk under `nextgen_dbt/models/dimensions/protocol_contracts/`. Read alongside the parent `nextgen_dbt/models/dimensions/CLAUDE.md` (canonical SCD2 retire-flag pattern + surrogate-key derivation hazard) and the dim's own `README.md` (three-tier classification: `contract_type` × `contract_subtype` × `asset_class`).

This file is the quick-reference for the `relationship_type` vocabulary on `gold_protocol_contracts_token_relationships`. For ratify-source governance debates, the authoritative source is the design doc at `nextgen_dbt/documentation/metrics/protocol_contracts_unified_design.md`.

---

## The two surfaces

The dim ships two related but distinct gold tables:

1. **`gold_protocol_contracts`** — address-level metadata. One row per `(chain, contract_address)` per SCD2 version. Carries `contract_type` (descriptive — what kind of contract this IS on-chain), `protocol_code`, `protocol_name`, token attributes for tokens, deployment info, retire flags. Used by analysts to answer "what is this address?"

2. **`gold_protocol_contracts_token_relationships`** — the junction crosswalk (new at Phase 1). One row per `(chain, contract_address, linked_chain, linked_token_address, relationship_type, active_from)` tuple. Captures pair-wise relationships between protocol-contracts and the tokens they hold / lock / wrap / collateralize. Used by derivation logic to compute per-flavor exclusion sets (`is_circulating_for_this_token__scrubbed`, etc.).

The crosswalk's analyst-facing JOIN to the dim is `vw_protocol_contracts_token_relationships_enriched` — denormalizes both endpoints. Reach for the enriched view rather than re-deriving the JOIN in every query.

---

## `relationship_type` vocabulary (v1, extensible)

Uniform `token_*` prefix + circulation-status suffix (`_held` / `_lock` / `_mint` = excluded under `_scrubbed`; `_circulating` = NOT excluded). Self-documenting at read time.

| Value | Directionality | Semantic | Suffix → circulation status | In `_scrubbed` exclusion-set? |
|---|---|---|---|---|
| `token_issuer_held` | token → held-by → address | Token's issuer/protocol holds inventory at the address (treasuries, reserves, premint vaults, peg-stability mechanisms, lockboxes). Covers all legacy Fork-C5 "issuer-controlled" semantics. | `_held` → excluded | **Yes** |
| `token_bridge_lock` | address → holds-bridge-locked → token | Token is bridge-locked at this address (cross-chain bridge custody, L2 canonical bridge custody, CCTP-style transmitter lockup). | `_lock` → excluded | **Yes** |
| `token_wrap_mint` | address → wraps/mints → token | Token is wrapped/minted via this address (wstETH wrap of stETH, wrapped-stablecoin per-chain mint contracts). | `_mint` → excluded | **Yes** |
| `token_collateral_circulating` | address → holds-as-collateral → token | Token is held as collateral for another protocol's logic (USDC at MakerDAO USDC PSM as DAI collateral; USDC at Aave as supplied collateral). Captured for analytics provenance. | `_circulating` → NOT excluded | **No** |

### Future-extension placeholders (reserved, not used in v1 seed)

| Value | Directionality | Semantic | Suffix → circulation status | Notes |
|---|---|---|---|---|
| `token_collateral_noncirculating` | address → locks-as-collateral → token | Token locked as collateral with no near-term exit (vs `_circulating` which is actively redeemable). Use sparingly. | `_noncirculating` → excluded | Reserved. |
| `token_lp_circulating` | address → holds-in-LP → token | Token in AMM LP position (USDC half of Uniswap V3 USDC/ETH pool). Analytically distinct from issuer-controlled. | `_circulating` → NOT excluded | Reserved; LP balances flow through normal circulating counts. |
| `token_cex_custody_circulating` | address → custodies → token | Token in known centralized-exchange custody. | `_circulating` → NOT excluded | Reserved. |
| `token_staked_for_governance_held` | address → stakes → token | Token staked in a governance lockup. | Likely `_held` → excluded | Reserved; defer until a flavor needs it. |

---

## Directionality — same schema, type-dependent read

The two crosswalk columns — `contract_address` and `linked_token_address` — are uniform across all rows, but the READ direction (which is the agent, which is the subject) flips based on `relationship_type`. This matters for human + agent readers wiring crosswalk seed rows — getting it backwards leads to mis-classified rows that silently survive PR review.

Plain-English read templates:

| `relationship_type` | Plain-English read |
|---|---|
| `token_issuer_held` | "`linked_token_address` IS ISSUER-HELD at `contract_address`" (the token's issuer holds inventory at the address). |
| `token_bridge_lock` | "`contract_address` HOLDS bridge-locked `linked_token_address`" (the address is the lock location for the token). |
| `token_wrap_mint` | "`contract_address` WRAPS/MINTS `linked_token_address`" (the address is the wrap-mint authority for the token). |
| `token_collateral_circulating` | "`contract_address` HOLDS `linked_token_address` as collateral" (the address is a third-party collateral holder). |

The schema stays uniform: two columns, one `relationship_type`. The JOIN/anti-join SQL never branches on `relationship_type` — only the human reading does.

```sql
WHERE pctr.contract_address = balance.address
  AND pctr.linked_token_address = balance.contract_address
  AND pctr.relationship_type IN ({{ flavor_exclusion_relationship_types() }})
```

---

## Governance — adding a new `relationship_type` value

Every new value MUST land via a PR that includes:

1. **Directionality declaration** — which column is the agent, which is the subject. Add to the directionality table above.
2. **Plain-English read pattern** — one sentence the reviewer can validate against the row at hand.
3. **Per-flavor inclusion decision** — for EVERY existing flavor (`_scrubbed`, `_all`, future `_strict` if it lands), explicitly state inclusion / exclusion. Don't leave the new value's flavor membership ambiguous.
4. **Suffix discipline** — `_held` / `_lock` / `_mint` / `_noncirculating` default to excluded under `_scrubbed`; `_circulating` defaults to NOT excluded. PR reviewer is free to challenge the default and require a different decision, but the suffix encodes the convention.
5. **Backfill strategy** — if existing crosswalk rows should reclassify to the new value (rare but possible), name them and the migration approach.

Touch-points for a new value (all in one PR):

- `models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv` — accepted_values test in `gold/schema.yml` and the seed schema.yml must include the new value.
- `models/dimensions/protocol_contracts/bronze/schema.yml` — bronze accepted_values mirror.
- `models/dimensions/protocol_contracts/silver/schema.yml` — silver accepted_values mirror.
- `models/dimensions/protocol_contracts/gold/schema.yml` — gold accepted_values + view accepted_values.
- This file (`CLAUDE.md`) — vocabulary table + directionality + governance ratify reference.
- `documentation/metrics/protocol_contracts_unified_design.md` — design doc is the canonical ratify source; update §2.A.iii vocabulary + §4 derivation impact + §6 flavor IN-lists.
- Per-flavor exclusion macros (Phase 3+) — `scrubbed_exclusion_relationship_types()` etc.

Reviewer responsibility — Bolton (semantic / design fidelity) confirms the vocabulary addition fits the design framing; Porter (mechanical / schema discipline) confirms every touchpoint is wired.

---

## Design thinking — why the crosswalk is shaped this way

### Why a separate junction crosswalk vs a column on the dim

The legacy `parent_contract_address` column on `gold_protocol_contracts` is a single-parent scalar. It cannot express:

- **Multi-token addresses.** A Polygon PoS bridge holds DAI + USDC + USDT custody. Single-parent forces either dropping two of the three tokens, or duplicating the bridge row under different `parent_contract_address` values — which breaks the dim's address-uniqueness invariant.
- **Per-pair semantics.** MakerDAO USDC PSM holds USDC as collateral backing DAI. The PSM is `contract_type='peg_stability_mechanism'` (descriptive); the per-token relationship is `token_collateral_circulating` (USDC) vs `token_issuer_held` (DAI). One contract_type, two distinct per-pair semantics — a column on the dim can't capture this.
- **Crosswalk presence != exclusion.** A row in the crosswalk records "we know about this relationship." Whether the row participates in a flavor's exclusion depends on the flavor's `relationship_type` IN-list. Same row, different flavor decisions.

### Why two-filter (Option B) vs single-filter

The Phase 3+ derivation anti-joins on BOTH `contract_type` IN the flavor's contract-type list AND `relationship_type` IN the flavor's relationship-type list. Defense-in-depth:

- A malformed crosswalk row (random EOA tagged `token_issuer_held`) silently excludes the token at that address under single-filter. Under two-filter, the dim acts as a validation surface — random EOAs don't appear in `protocol_contracts` at all, so the `contract_type` JOIN returns no row, no exclusion.
- The dim's `contract_type` is descriptive (what kind of contract this IS). The crosswalk's `relationship_type` is per-pair (what role this address-token pair plays). Both filters must match for the anti-join to fire — neither alone is the full exclusion semantic.

### Why uniform `token_*` naming + circulation-status suffix

The vocabulary needs to convey both the relationship semantic AND the default exclusion behavior at read time:

- **Uniform prefix `token_*`** — every relationship is about a token, regardless of directionality. Saves the reader from having to memorize per-value naming.
- **Circulation-status suffix** — `_held` / `_lock` / `_mint` / `_noncirculating` = excluded by default under `_scrubbed`; `_circulating` = NOT excluded by default. Reading the value tells you the flavor decision without having to look up the IN-list.
- **Convention enforcement at PR time** — a new `_held`-suffixed value defaults to inclusion in `_scrubbed`'s exclusion-set; a new `_circulating`-suffixed value defaults to exclusion from it. Reviewers can challenge the default; the suffix is a sane starting point.

### Why `_scrubbed` excludes `_held` + `_lock` + `_mint` but NOT `_circulating`

Legacy parity. The pre-crosswalk `_scrubbed` flavor's exclusion-set is `contract_type IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` (post-umbrella-rename; the legacy pre-rename form used `'pegkeeper'` and `'psm'` as separate Level-1 values — the rename collapses them under one umbrella while preserving the exclusion semantic). Translating to the per-pair vocabulary:

- `treasury` → `token_issuer_held` (issuer's reserve)
- `bridge` → `token_bridge_lock` (bridge custody)
- `peg_stability_mechanism` (issuer-side) → `token_issuer_held` (issuer-controlled supply)
- `premint` → `token_issuer_held` (pre-distribution mint vault)
- `wrapper` → `token_wrap_mint` (wrap-mint authority)

The load-bearing case is MakerDAO USDC PSM — `contract_type='peg_stability_mechanism'` BUT the per-pair semantic is `token_collateral_circulating` (USDC is third-party collateral, not issuer-controlled). Under single-filter exclusion that keyed on the contract_type umbrella alone, USDC at MakerDAO PSM was incorrectly excluded; under per-pair `_scrubbed` it stays circulating. This is the design's primary correctness win.

### Why `peg_stability_mechanism` stays as a valid `contract_type`

Iteration #4 ratify (vs prior iterations that proposed retiring it). The umbrella name itself was reshaped in a follow-up ratify — Option B collapses the historical `pegkeeper` + `psm` Level-1 values under a single `peg_stability_mechanism` umbrella, with vendor implementations moved to `contract_subtype` (`maker_psm`, `sky_lite_psm`, `curve_pegkeeper`, `frax_amo`, etc.). The design rationale below applies to the post-rename umbrella; pre-rename references in legacy code/seed are subject to a separate sweep.

Rationale for keeping the umbrella as a valid `contract_type`:

- A peg-stability mechanism IS a kind of on-chain contract — describing what the contract IS at address-level is a correct descriptive label. The mechanism is real and named; deleting the label loses analytical fidelity.
- The exclusion decision was wrong under single-filter, not the descriptive label. The fix is per-pair (`relationship_type`), not retiring the address-level `contract_type`.
- Under two-filter, `contract_type='peg_stability_mechanism'` matches the `_scrubbed.contract_type_filter` list, but the per-pair `relationship_type` decides whether the (address, token) pair is exclusion-relevant. MakerDAO USDC PSM gets `contract_type='peg_stability_mechanism'` (+ `contract_subtype='maker_psm'`) + crosswalk row `relationship_type='token_collateral_circulating'` → not excluded under `_scrubbed`. Sky DssLitePsm gets `contract_type='peg_stability_mechanism'` (+ `contract_subtype='sky_lite_psm'`) + `relationship_type='token_issuer_held'` (DAI's issuer) → excluded under `_scrubbed`. Same `contract_type`, different per-pair decisions, both correct.

---

---

## Composite (chain, contract_address) FK on the crosswalk

The crosswalk's two endpoints — `(chain, contract_address)` and `(linked_chain, linked_token_address)` — each carry a denormalized composite-FK column derived in bronze:

| Endpoint | Derived column | Construction |
|---|---|---|
| Address side | `contract_artemis_protocol_contract_id` | `concat(contract_artemis_chain_id, ':', lower(contract_address))` |
| Linked-token side | `linked_artemis_protocol_contract_id` | `concat(linked_artemis_chain_id, ':', lower(linked_token_address))` |

Byte-equal to `gold_protocol_contracts.artemis_protocol_contract_id` (the dim's own composite surrogate, constructed identically in `bronze_protocol_contracts`). **Case discipline: unconditional `lower()` on the address — even on case-sensitive VMs (SVM / XRPL / TVM / STELLAR / TON).** The visible `contract_address` / `linked_token_address` columns on the crosswalk preserve case for those VMs (matching the dim's visible column behavior), but the surrogate-targeting composite-FK columns MUST mirror the dim's surrogate's unconditional `lower()` or they will silently mismatch on every case-sensitive VM — empirically caught during PR validation when SVM / TVM rows fired as composite-FK orphans purely from case drift. The dim's surrogate uses unconditional `lower()` deliberately for MERGE stability; the derived FK on the crosswalk must follow the same rule.

### Why materialize the composite FK (vs a custom singular test)

1. **Reuses the standard `relationships` test infrastructure** — gold `schema.yml` keys on `gold_protocol_contracts.artemis_protocol_contract_id` (single-column on the FK target side, even though the target's natural key is composite). No custom singular SQL needed.
2. **Single-column FK on `contract_address` alone is structurally false-positive-permissive** for deterministic-deployment addresses present on multiple chains in the dim. The chain-aware composite FK closes that gap.
3. **Downstream JOIN ergonomics** — consumers can JOIN crosswalk → dim composite in one column rather than reconstructing the chain+address tuple.

### Surrogate-key hazard envelope

The composite-FK columns share the same hazard envelope as the existing `*_artemis_chain_id` denormalizations on this crosswalk: an operator UPDATE on the parent dim's `artemis_chain_id` for a given chain would strand crosswalk rows on the stale chain hash until the next bronze refresh re-derives them. The bronze model re-derives every run from canonical chains_lookup state, so any stranding is one-run-deep. Crosswalk silver is `incremental + merge` keyed on the content-hash surrogate (not the chain hash), so the stranding doesn't propagate beyond bronze. See `models/dimensions/CLAUDE.md` "Surrogate-key derivation hazard" for the broader pattern.

---

## Cross-references

- `documentation/metrics/protocol_contracts_unified_design.md` — authoritative ratify source for governance debates + the full 5-phase rollout plan.
- `models/dimensions/CLAUDE.md` — parent SCD2 dim convention (retire-flag pattern, surrogate-key derivation hazard, detective test).
- `models/dimensions/protocol_contracts/README.md` — three-tier classification (`contract_type` × `contract_subtype` × `asset_class`) + parity-logic umbrella treatment.
- `models/dimensions/protocol_contracts/gold/vw_protocol_contracts_token_relationships_enriched.sql` — analyst surface (denormalized crosswalk JOIN to dim).
