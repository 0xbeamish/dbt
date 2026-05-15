# Chains Dim — CLAUDE.md

Operator guidance for `nextgen_dbt/models/dimensions/chains/`. Read alongside the parent `nextgen_dbt/models/dimensions/CLAUDE.md` (SCD2 retire-flag pattern + the chains carve-out) and the local `README.md` (layer responsibilities + design decisions).

This file codifies two operational guardrails surfaced via the 2026-05-15 Phase B sanitization audit (`~/farm-artemis-data/lumbergh/planning/2026-05-15-chains-metadata-sanitization-audit-peter.md`):

1. The SCD2 column-value-rename pitfall on a delete-by-absence dim.
2. The legitimate multi-VM-row precedent (sei, tron) — *do not* drop these duplicates as part of a future audit.

---

## Guardrail 1 — SCD2 column-value-rename procedure (operator-required)

**The problem.** `chains_seed.csv` is the natural-key carrier for the chains dim. The dim follows the delete-by-absence carve-out documented in the parent `nextgen_dbt/models/dimensions/CLAUDE.md` ("Candidate carve-out: chains"). Delete-by-absence works correctly for **row deletions** (the silver lead/lag boundary closes the prior `is_current=TRUE` row when no replacement arrives for that natural-key).

It does **NOT** close the prior `is_current=TRUE` row when the rename is on a **natural-key column value** — i.e. when an operator edits a row's `vm_type` (or any other NK column) from one value to another rather than deleting the row.

Mechanism: silver's SCD2 windowing keys on `(chain, vm_type)`. Renaming `vm_type='move'` → `vm_type='movevm'` for aptos creates a *new partition* with a fresh `(chain, vm_type)` tuple. The new partition gets a fresh `is_current=TRUE` row at the rename timestamp. But the **old partition** (with `vm_type='move'`) retains its prior `is_current=TRUE` row indefinitely — there's no replacement-row arrival to close it via lead/lag, because no row in the seed carries the old NK any more.

Result: an **orphan `is_current=TRUE` row** in both silver and gold for the old NK. Downstream consumers that don't pin both `chain` AND `vm_type` (e.g., `WHERE chain='aptos' AND is_current=true`) see N=2 rows and fan out at CROSS JOIN — the 2026-05-07 Tron + Sei bronze duplicate incident (PR #4395), and the 2026-05-14 / 2026-05-15 aptos + near orphans (PRs #4596 + #4618).

### Required procedure for an NK-column rename

When renaming a natural-key column value in `chains_seed.csv` (or any analogously delete-by-absence-managed dim):

1. **Land the seed edit + companion bronze/macro/script updates** in the PR (the NK rename half).
2. **In the same PR or an immediate follow-up**, the operator runs a one-time UPDATE on the orphan SCD2 partition in silver + gold to close its `is_current=TRUE` row:

    ```sql
    -- Template — adjust column names / values per the rename.
    USE WAREHOUSE COMMON;

    UPDATE GOLD.CHAINS_METADATA.CHAINS
    SET is_current = FALSE,
        effective_end_ts = current_timestamp()::timestamp_ntz
    WHERE chain = '<chain_name>'
      AND vm_type = '<OLD_vm_type_value>'  -- the deprecated NK value
      AND is_current = TRUE;

    -- Same UPDATE on the silver layer if it exposes the column.
    ```

   Run target: **prod** (with Chris explicit sign-off). NOT a regular `dbt run` — this is a manual DML maintenance step.

3. **Verification**: the dim's `unique_combination_of_columns(name=unique_current_chains)` test stays green AND `SELECT chain, COUNT(*) FROM GOLD.CHAINS_METADATA.CHAINS WHERE is_current=TRUE GROUP BY chain HAVING COUNT(*) > 1` returns zero rows.

### Why not handle this automatically?

- A `delete_by_pk` predicate could be added to silver's lead/lag windowing to close orphans on rename, but it would also close legitimate **multi-VM** rows (sei, tron — see Guardrail 2 below). Conditional handling needs operator intent (was this a rename, or a multi-VM addition?), which a one-time UPDATE encodes via per-rename judgment.
- The chains-carve-out's `test_chain_assignment_returns_single_row` only validates **EVM-scope** chains (`vm_type='evm'`); non-EVM orphans pass silently. Strengthening the test to cross-validate every chain against `evm_chains_config()` + an analogous registry for non-EVM is plausible follow-up but adds maintenance.

The current pattern: rename PR + operator UPDATE + this CLAUDE.md note as the durable instruction.

### Cross-refs

- Parent CLAUDE.md (carve-out reasoning): `nextgen_dbt/models/dimensions/CLAUDE.md` "Candidate carve-out: chains".
- Macro that guards CROSS JOIN fan-out at bronze-side callers: `nextgen_dbt/macros/chain_assignment.sql`.
- Audit doc that surfaced this pattern: `~/farm-artemis-data/lumbergh/planning/2026-05-15-chains-metadata-sanitization-audit-peter.md` §1 F1/F2/F3 + §"PROPOSED CONSOLIDATION SHAPE → SCD2 considerations".
- Historical incident: PR #4395 (mantle dup), PR #4596 (aptos `move`→`movevm`), PR #4618 (near `near`→`nearvm`).

---

## Guardrail 2 — Legitimate multi-VM rows (sei, tron) — do NOT drop

`chains_seed.csv` contains two chains with **intentional dual rows** — each row pins a real, separate VM context for the same chain slug:

### sei

- Row A: `(sei, evm)` — Sei EVM execution layer; `chain_id_number=1329`, `eip155` format, `native_token_decimals=18`.
- Row B: `(sei, cosmos)` — Sei Cosmos-SDK base layer; `chain_id_number=pacific-1`, `cosmos` format, `native_token_decimals=6`.

Sei runs both layers natively. The chains_seed treats each as its own SCD2 partition; bronze callers pin per-VM via `chain_assignment('sei', 'evm')` (EVM-shaped staging) vs `chain_assignment('sei', 'cosmos')` (Cosmos-shaped staging). Protocol_contracts rows reference one or the other depending on whether the contract is EVM-deployed or IBC-denom.

### tron

- Row A: `(tron, evm)` — TRON's EVM-compatible smart-contract surface (TRC-20 ≈ ERC-20); `chain_id_number=728126428`, `eip155` format. Bronze tron models live under `nextgen_dbt/models/chains/evm/tron/` and call `chain_assignment('tron', 'evm')`.
- Row B: `(tron, tvm)` — TRON's underlying VM (TRON Virtual Machine) as the canonical chain-VM identity. Protocol_contracts rows for TRC-20 tokens use this row (legacy classification mirrors the historical `fact_tron_*` tables).

Both rows are load-bearing — dropping either breaks a live caller. Bronze pipeline reads (tron, evm); protocol_contracts dim references (tron, tvm).

### When a future audit flags these as duplicates

The `(chain)` column alone is **not** the natural key for chains_seed — the natural key is `(chain, vm_type)` per `tests.yml`'s `unique_chains_seed_natural_key` test. Dual rows for the same `chain` slug with different `vm_type` are SCD2-legal. The `chain_assignment` macro (`nextgen_dbt/macros/chain_assignment.sql`) requires callers to pass `vm_type` precisely so multi-VM chains don't fan out at CROSS JOIN time.

**Action:** when reviewing a future PR that proposes dropping a sei or tron row, push back. Confirm the proposed drop isn't an inadvertent consolidation that would break the bronze pipeline (sei) or the protocol_contracts taxonomy (tron). Multi-VM is the data truth, not a bug.

### Cross-refs

- `nextgen_dbt/macros/chain_assignment.sql` (the per-call vm_type guard).
- `nextgen_dbt/macros/chain_assignment.sql:9-15` docstring — the 2026-05-07 Tron + Sei incident precedent.
- Audit doc §1 F2 (sei) + §1 F3 (tron) — both flagged "P1, multi-VM by design — document".
