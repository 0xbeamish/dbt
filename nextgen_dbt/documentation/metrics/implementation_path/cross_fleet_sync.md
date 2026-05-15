# Cross-fleet sync

**Purpose:** which fleets ship which PRs, in what order, to land the premint methodology fold-in cleanly.

**Source:** Samir Lens 4 — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-implementation-samir.md` §3.

---

## §1 — Fleet inventory + scope

| Fleet | What they ship | PR count for Phase 1 |
|-------|----------------|----------------------|
| **dbt fleet** (Porter, Peter, Bolton, Samir) | Seed-CSV additions + enriched view predicate extension + `legacy_all_filter` case expression | 1-2 dbt PRs |
| **Engineering fleet** (Erlich's domain — gokustats-back-end) | Dagster wiring, ingestion lanes | **0 PRs** — no orchestration touch |
| **Hub backend** (Gilfoyle) | UI / cache layer | **0 PRs** — comparison views auto-recompute downstream |
| **Cross-fleet** (Chris) | Ratify path M/F/H decision per Peter Lens 1 Q1 | 1 ratify call |

**Total fleet scope: 1-2 dbt PRs.** Well within Lumbergh's 2-PR threshold; no scope-exceeds escalation.

---

## §2 — PR sequencing options

### Option I — Single combined PR

One dbt PR landing all three changes together:

- `models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` — Option X Part 1 seed additions (ETH initial scope)
- `models/core/evm/vw_evm_token_transfers_enriched.sql` lines 87, 96, 123, 129 — Option X Part 2 predicate extension
- `models/core/evm/vw_evm_address_balances_enriched.sql` line 64 — Option X Part 2 predicate extension
- `macros/comparison/legacy_all_filter.sql` Phase 1 CTE — Lens 4 add-on case expression

**Pros:** atomic landing; single Snowflake re-materialization cycle; can't deploy in a half-state.
**Cons:** larger blast radius; review burden split across multiple reviewer expertises (Bolton on schema seed, Porter on macro logic).

### Option II — Two sequenced PRs

- **PR A (Bolton-authored, Option X Parts 1+2):** seed-CSV + predicate extension. Doesn't touch parity macro. Effect: `is_from/to_reserve_address` flag becomes TRUE for ETH premint rows.
- **PR B (Samir or Peter-authored, Lens 4 add-on):** `legacy_all_filter` case expression that zeros `amount_usd_legacy` when reserve_address flag is TRUE.

Sequence: PR A → merge → next image build → parity cube reads new flag values BUT still sums them (no behavioral change yet) → PR B → merge → next image build → parity cube zeros them → drift closes.

**Pros:** clean separation; each PR is reviewer-domain-aligned (PR A → schema review, PR B → parity logic review); easier rollback per layer.
**Cons:** two-step deploy; intermediate state where PR A is in but PR B isn't (flag flipped but parity not yet using it — no harm but wastes a refresh).

### Recommendation

**Option II (two sequenced PRs).** Reasoning:

1. PR A is the load-bearing data + schema-pattern change; needs Bolton's schema review + Chris ratify on path M/F/H. Standalone makes that ratify easier.
2. PR B is the parity-cube zero-out — small mechanical change Porter can review in isolation.
3. Intermediate state (PR A in, PR B out) is harmless — flags flip TRUE for premint rows but parity cube's sum still includes them. No regression vs today.

Surface to Lumbergh for final sequencing call.

---

## §3 — Out-of-fleet dependencies

### R1 (quality_hub Dagster wiring) — independent, MERGED

PR #5563 (Samir, 2026-05-13) wired `daily_nextgen_quality_hub_job` + sensor. **Independent of this Phase 2 fold-in.** Once Phase 2 lands, the QH job auto-fires and recomputes `agg_comparison_*` cubes against the new methodology.

### R5 (metrics sensor re-arm) — blocker for runtime reach, NOT for landing

`daily_nextgen_metrics_job_after_daily_nextgen_evm_core_job` sensor is STOPPED (verified live 2026-05-13). Until R5 clears, the parity cube doesn't refresh daily — Phase 2 code lands but Snowflake state stays at pre-fix values.

**Workaround:** manual `dbt run --select parity_agg_daily_evm_token_transfer_metrics --target prod` post-merge. Per Chris's recent pattern, this is the operational path while R5 is held.

R5 blocker chain (Slydell-a Path A + Path B/C2) is documented in `~/farm-artemis-data/samir/planning/2026-05-12-metrics-sensor-rearm-blocked.md`. Resolution is its own multi-PR sequence — out of scope for this Phase 2 fold-in.

### Peter's Step 5 ETH parity-cube rebuild — sequencing aligned

Peter's `~/farm-artemis-data/peter/planning/2026-04-30-metrics-mart-operational-reset.md` Step 5 is an ETH-first parity-cube rebuild. **Time the Phase 2 PR merge to land BEFORE Peter's Step 5** — the rebuild then naturally picks up the new methodology in one shot. Alternative: land Phase 2 after Step 5 and do a separate one-time full-refresh on ETH parity cube (gated by `allow_full_refresh_token_transfer_metrics_parity` var, which is `false` by default per `protect_from_full_refresh` tag).

Surface to Lumbergh to coordinate timing with Peter.

---

## §4 — Hub backend / cache layer — automatic downstream

The hub backend (Gilfoyle's domain) reads from `CORE.QUALITY_HUB.agg_comparison_chain_contract_date` and sibling cubes. These cubes are downstream of the parity cube + comparison views, all of which auto-recompute on next refresh of the underlying tables.

Gilfoyle PR #245 (recently merged) addresses the cache-bust mechanism — once the QH cubes update, the hub backend's cache layer re-fetches. **No hub backend PR needed for Phase 2.**

Cache invalidation cadence is out of my read scope (different repo per `lumbergh/planning/2026-05-13-quality-hub-orchestration-review-samir.md` §6 R4). If the hub backend's cache TTL is long enough to mask the fix from end users, a Layer 4 cache-bust dispatch may be needed post-merge. Surface if observed.

---

## §5 — Risk inventory

| Risk | Likelihood | Mitigation |
|------|------------|------------|
| PR A merges, PR B doesn't (forgotten) | LOW | Sequenced PRs cross-link in PR body + sequencing.md cite |
| Phase 2 lands after Peter's Step 5 → historical residue stays | MEDIUM | Time merge before Step 5; alternatively run a one-time full-refresh post-merge (Chris ratify) |
| R5 stays blocked → Phase 2 code lands but no runtime effect | HIGH (R5 has its own blocker chain) | Manual `dbt run` post-merge (per Chris's recent pattern); flag in PR body |
| Path M/F/H ratify shifts after PR A is open → re-roll seed | MEDIUM | Surface to Chris for ratify BEFORE PR A opens |
| Premint seed row coverage gap surfaces post-merge (a contract Joanna missed) | LOW | Operator-driven follow-up seed PR per §4 of `source_data_ingestion.md` |

---

## Cross-references

- [`minimal_parity_cube_fix.md`](minimal_parity_cube_fix.md) — the parity-cube change, scoped to Lens 4 add-on
- [`source_data_ingestion.md`](source_data_ingestion.md) — seed-CSV maintenance + no gokustats lane
- [`backwards_compat_rollout.md`](backwards_compat_rollout.md) — ETH-only Phase 1 mechanism + Phase 2 expansion
- [`sequencing.md`](sequencing.md) — timing with R1, R5, Peter's Step 5
- [`../legacy_methodology/asymmetries_verified.md`](../legacy_methodology/asymmetries_verified.md) — path M/F/H decision context
