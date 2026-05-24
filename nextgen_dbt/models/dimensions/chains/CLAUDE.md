# Chains Dim — CLAUDE.md

Operator guidance for `nextgen_dbt/models/dimensions/chains/`. Read alongside the parent `nextgen_dbt/models/dimensions/CLAUDE.md` (SCD2 retire-flag pattern + the chains carve-out) and the local `README.md` (layer responsibilities + design decisions).

Two operational guardrails:

1. The SCD2 column-value-rename pitfall — the previous manual-UPDATE procedure documented here is **DEPRECATED and DOES NOT WORK**. Replaced by an issue-route workflow until Phase 2 lands.
2. The legitimate multi-VM-row precedent (sei, tron) — *do not* drop these duplicates as part of a future audit.

---

## Guardrail 1 (DEPRECATED — DO NOT FOLLOW THE OLD PROCEDURE)

**Previous version of this guardrail (commit 2026-05-15) documented a manual UPDATE procedure to close SCD2 orphan rows after a natural-key column-value rename (e.g. aptos `vm_type='move'`→`'movevm'`). THAT PROCEDURE DOES NOT WORK.**

### Why the old procedure fails

The silver_chains_metadata model re-derives `is_current = (next_change_ts IS NULL)` on every rebuild via LEAD windowing over `(chain, vm_type)` partitions (silver line 365). Operator-set `IS_CURRENT=FALSE` values are silently overwritten back to `TRUE` on the next Dagster run because:

- `bronze_chains_metadata` is `incremental, merge` keyed on `(chain, vm_type, observed_at)` — old NK rows persist in bronze forever.
- `silver_chains_metadata` reads bronze with `observed_at > max(silver.ingested_at)` — a deleted/renamed-away NK never produces a new bronze row, so silver sees no non-arrival signal.
- The `existing_rows` CTE in silver pulls all silver columns EXCEPT `IS_CURRENT` on read — operator-set `IS_CURRENT=FALSE` is dropped, then `is_current` is re-derived from LEAD windowing.

The "delete-by-absence carve-out" framing in the parent `dimensions/CLAUDE.md` does **not** apply to chains for this reason. Bronze-driven dims like `coingecko_token_contracts` close by absence because silver reads bronze in full; chains' silver is incremental and forecloses that path.

Samir's mechanism trace documents the exact code path + Snowflake `query_id` evidence (Dagster run cbadb747-fef8-464c-ba66-716258525231 reverted prior operator UPDATEs):

- `~/farm-artemis-data/lumbergh/planning/2026-05-15-chains-scd2-rebuild-mechanism-samir.md`

### Current operator workflow (interim, until Phase 2 lands)

**DO NOT rename NK column values (`vm_type`, `chain`) in `chains_seed.csv`.**

`is_active` is currently metadata only for chains. It is carried through
bronze/silver/gold and included in the SCD2 attribute hash, but it is not yet an
`is_current` gate and `chain_assignment` does not filter on it. Do not treat
`is_active=FALSE` as an operational kill switch until Phase 2 lands.

If you must rename:

1. **File a blocking GitHub issue** describing the rename intent + the chain(s) + column(s) + the downstream caller files that would need to flip.
2. **Lumbergh routes to the data-fleet** for a coordinated PR + prod **DELETE** (NOT UPDATE) of the orphan rows. The DELETE survives rebuilds because silver's incremental filter (`observed_at > max(ingested_at)`) prevents bronze's historical rows from re-promoting back to silver.
3. **The detective test** `tests/dimensions/chains/assert_chains_seed_nk_alignment_with_dim_current.sql` surfaces orphan emergence on the next test run. Trust it as the gate. Initial severity is `warn` (Phase 1) — flips to `error` once Phase 2 lands.

### Phase 2 plan (sequenced; Chris ratify tg 3887)

Chains will adopt the canonical B-N retire-flag pattern (`is_active` + `deprecated_date` columns on `chains_seed.csv`) — aligns with `protocol_contracts` + `protocols` per `nextgen_dbt/models/dimensions/CLAUDE.md`'s "Canonical retire-flag pattern" section. Once Phase 2 lands, the operator workflow becomes:

1. Edit `chains_seed.csv`: set old row's `is_active=FALSE` + `deprecated_date=today`; add new row with `is_active=TRUE`.
2. SCD2 closes the orphan automatically via updated silver predicate: `is_current = (LEAD IS NULL AND is_active=TRUE AND (deprecated_date IS NULL OR deprecated_date > current_date))`.
3. The detective test continues to pass; no manual prod DML required.

The detective test naturally extends to retire-aware HYBRID shape per the dimensions/CLAUDE.md convention.

### Cross-refs

- Detective test: `nextgen_dbt/tests/dimensions/chains/assert_chains_seed_nk_alignment_with_dim_current.sql`.
- Mechanism trace: `~/farm-artemis-data/lumbergh/planning/2026-05-15-chains-scd2-rebuild-mechanism-samir.md`.
- System trace: `~/farm-artemis-data/peter/projects/dbt/documentation/plans/2026-05-15-chains-pipeline-system-trace-peter.md`.
- Future-proof design synthesis: `~/farm-artemis-data/lumbergh/planning/2026-05-15-chains-metadata-future-proof-design-synthesis.md`.
- Parent CLAUDE.md (retire-flag pattern + carve-out reasoning): `nextgen_dbt/models/dimensions/CLAUDE.md`.
- Macro that guards CROSS JOIN fan-out at bronze-side callers: `nextgen_dbt/macros/chain_assignment.sql`.
- Historical incident PRs: #4395 (mantle dup), #4596 (aptos `move`→`movevm`), #4618 (near `near`→`nearvm`), #4626 (Phase B sanitization).

---

## Guardrail 2 — Legitimate multi-VM rows (sei, tron) — do NOT drop

`chains_seed.csv` contains two chains with **intentional dual rows** — each row pins a real, separate VM context for the same chain slug:

### sei

- Row A: `(sei, evm)` — Sei EVM execution layer; `chain_id_reference=1329`, `eip155` format, `native_token_decimals=18`.
- Row B: `(sei, cosmos)` — Sei Cosmos-SDK base layer; `chain_id_reference=pacific-1`, `cosmos` format, `native_token_decimals=6`.

Sei runs both layers natively. The chains_seed treats each as its own SCD2 partition; bronze callers pin per-VM via `chain_assignment('sei', 'evm')` (EVM-shaped staging) vs `chain_assignment('sei', 'cosmos')` (Cosmos-shaped staging). Protocol_contracts rows reference one or the other depending on whether the contract is EVM-deployed or IBC-denom.

### tron

- Row A: `(tron, evm)` — TRON's EVM-compatible smart-contract surface (TRC-20 ≈ ERC-20); `chain_id_reference=728126428`, `eip155` format. Bronze tron models live under `nextgen_dbt/models/chains/evm/tron/` and call `chain_assignment('tron', 'evm')`.
- Row B: `(tron, tvm)` — TRON's underlying VM (TRON Virtual Machine) as the canonical chain-VM identity. Protocol_contracts rows for TRC-20 tokens use this row (legacy classification mirrors the historical `fact_tron_*` tables).

Both rows are load-bearing — dropping either breaks a live caller. Bronze pipeline reads (tron, evm); protocol_contracts dim references (tron, tvm).

### When a future audit flags these as duplicates

The `(chain)` column alone is **not** the natural key for chains_seed — the natural key is `(chain, vm_type)` per `tests.yml`'s `unique_chains_seed_natural_key` test. Dual rows for the same `chain` slug with different `vm_type` are SCD2-legal. The `chain_assignment` macro (`nextgen_dbt/macros/chain_assignment.sql`) requires callers to pass `vm_type` precisely so multi-VM chains don't fan out at CROSS JOIN time.

**Action:** when reviewing a future PR that proposes dropping a sei or tron row, push back. Confirm the proposed drop isn't an inadvertent consolidation that would break the bronze pipeline (sei) or the protocol_contracts taxonomy (tron). Multi-VM is the data truth, not a bug.

### Cross-refs

- `nextgen_dbt/macros/chain_assignment.sql` (the per-call vm_type guard).
- `nextgen_dbt/macros/chain_assignment.sql:9-15` docstring — the 2026-05-07 Tron + Sei incident precedent.
- Audit doc §1 F2 (sei) + §1 F3 (tron) — both flagged "P1, multi-VM by design — document".
