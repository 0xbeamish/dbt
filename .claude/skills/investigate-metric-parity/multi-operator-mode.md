# Multi-Operator Mode — Per-Role Responsibilities + Handoffs

**This is the secondary mode** of the `investigate-metric-parity` skill. The default mode (described in `SKILL.md`) is single-session subagent orchestration — one user invokes the skill, the orchestrator spawns subagent personas via the `Agent` tool, the user makes the pause-point decisions, the iteration runs end-to-end.

Use **multi-operator mode** when:

- Multiple humans are available and want to specialize per phase (an analyst writes investigations, a data engineer authors PRs, an ops engineer runs slim-slice rebuilds, etc.).
- Multiple iterations are running in parallel and the throughput gain from parallelism outweighs the coordination overhead.
- The team has stable per-role context that compounds across iterations (specialization beats general-purpose for the second-and-subsequent gap of a known pattern).

The lane structure below mirrors the five subagent personas from default mode 1:1 — each lane is one phase, with the same scope, success criteria, and return format as the corresponding `phases/<persona>.md`. The difference is the worker: subagent in default mode, human in this mode.

Lanes are described as **roles**, not people. Any team member can fill any lane on a given iteration; specialization compounds when the same person consistently fills the same lane across iterations.

---

## Lane 1 — Investigator (analyst lens)

**Owns:** Phase 1 (gap identification + characterization).

Mirrors `phases/investigator.md`.

**Responsibility:** start from the gap as it appears in the Quality Hub UI or `agg_comparison_chain_contract_date`. Pull the failing tuple. Characterize the gap shape (axis / direction / magnitude / recency / scrubbed-vs-raw signal). Pull sibling-passing contracts as precedents. Confirm upstream raw data is reachable.

**Output artifact:** a planning doc in the team's planning directory with the structure from `phases/investigator.md` "Return format" section.

**Hand-off:** post the plan doc to the appropriate channel + ping Lane 2 (semantic-classifier) with the proposed classification hint.

**Hand-off criteria:** the characterization is **empirically grounded** — every claim about a value, a count, or a filter is backed by a query result. Hypotheses without queries are flagged "pending empirical confirmation," not stated as fact.

---

## Lane 2 — Semantic-classifier (semantic lens)

**Owns:** Phase 2 trace + classification (the first pause-point in default mode).

Mirrors `phases/semantic-classifier.md`.

**Responsibility:** read the investigator's plan doc. Walk the legacy and nextgen paths end-to-end with file:line evidence. Identify the first layer where the paths diverge. Classify to exactly one decision-tree terminal (d / e / f.1 / f.2 / g per `decision-tree.md`). Recommend a specific fix shape with the exact values / rows / lines required.

**Output artifact:** a trace doc with the "Return format" structure from `phases/semantic-classifier.md`, recorded in the team's planning directory OR appended to the investigator's doc as a Phase 2 section.

**Decision authority:**

- Picking a value from the existing enum (`token_issuer_held`, `token_bridge_lock`, `token_wrap_mint`, `token_collateral_circulating`, etc.): semantic-classifier alone, no escalation.
- Extending the enum with a new value: semantic-classifier authors the proposal; requires explicit ratify upstream before the PR can merge (per `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` governance section).
- Re-categorizing an existing dim row (checkpoint f.1): semantic-classifier alone IF the change is within the existing enum and the row is not a load-bearing reference (e.g. a major stablecoin's contract row). Load-bearing rows require escalation.

**Hand-off:** ping Lane 3 (author) with the classification + the chosen values. If escalation is needed, post the proposal to the ratify chain; pause the iteration until ratified.

---

## Lane 3 — Author (dbt-logic lens)

**Owns:** Phase 3 fix authorship — the actual code or seed change.

Mirrors `phases/author.md`. Splits by terminal classification:

### Lane 3a — Cube author (terminals d, g)

For logic gaps (d) and universe-expansion (g), the fix touches model SQL, macros, or gate macros.

**Responsibility:**

- Edit the cube SQL / comparison view SQL / macro per the classifier's recommendation
- Add or update schema.yml tests if column shape changes
- Run `dbt parse` + `dbt compile` against dev to validate
- For touches on TB-scale cubes (token_transfers, address_balances), loop in cost review (see the cross-cutting cost-reviewer lane below)
- Open PR; tag the ratify chain in the body

**Hand-off:** ping Lane 4 (slim-slice operator) with the PR url + the post-merge re-mat command sequence. For logic-gap PRs that ship via the standard Dagster daily cadence, no slim-slice needed — Lane 5 (verifier) picks up after the next daily run.

### Lane 3b — Seed PR author (terminals e, f.1)

For dim-row gaps (e) and category corrections (f.1), the fix is a seed CSV edit. Either the investigator or a dedicated author can write the seed PR — the investigator typically does, since they have the empirical context (which address, what relationship, what date the row entered).

**Responsibility:**

- Add or edit the row(s) in the appropriate seed CSV (see `decision-tree.md` checkpoint (e) for the three relevant seeds)
- Confirm the new row's `relationship_type` / `contract_type` matches the classifier's decision
- Validate the schema.yml `accepted_values` test will pass (especially if extending into a value not previously used on that contract)
- Open PR; reference the investigator's deep-dive doc + the classifier's decision in the body

**Hand-off:** ping Lane 4 with the PR url + the post-merge re-seed + SCD2 regen + slim-slice command sequence.

### Lane 3c — Vocabulary author (terminal f.2)

For vocabulary extensions, the PR is heavyweight (multi-file per the governance protocol). The semantic-classifier IS the vocabulary author for this terminal — the same person owns the ratify trail and the implementation.

**Responsibility:** the full 5-touchpoint contract per `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` governance section. Pause the iteration until the vocabulary-extension PR merges; only then proceed to checkpoint (e) for the row that uses the new value.

---

## Lane 4 — Slim-slice operator (production-mat lens)

**Owns:** Phase 4 post-merge re-mat sequence. Drives the slim-slice runbook in `nextgen_dbt/models/metrics/CLAUDE.md`.

Mirrors `phases/operator.md`.

**Responsibility:**

- Pre-auth Snowflake (`snowsql -c artemis -q "SELECT 1;"`)
- Pull latest `main` to confirm the merged PR is on disk
- Execute the author's command sequence step-by-step
- Capture per-step wall clock, warehouse, rows affected, exit code
- Re-run `+gold_<dim>` for SCD2 propagation (if a dim was modified)
- Re-run core/evm fact layer with `fully_backfill_contracts=['<address>']` or `fully_backfill_chains=['<chain>']`
- Re-run the contract-grain metric cubes upstream of the Quality Hub SSOT
- Re-run the Quality Hub SSOT + chain rollups
- Confirm SSOT `max(run_date)` advanced post-rebuild

**Output artifact:** a slim-slice run report — date, PR ref, command sequence executed, per-step wall-clock + warehouse + credit estimates, exit codes, any error or warning observed.

**Hand-off:** ping Lane 5 (verifier) with the run report + the (chain, contract, metric, post-mat run_date) tuple to verify.

---

## Lane 5 — Verifier (analyst lens, post-fix)

**Owns:** Phase 5 verification — confirm the gap closed and no regression was introduced.

Mirrors `phases/verifier.md`.

**Responsibility:**

- Re-query `agg_comparison_chain_contract_date` for the affected (chain, contract, metric) at the operator's `run_date`
- Confirm `status_legacy_vs_scrubbed = 'pass'` for the metric(s) targeted by the fix
- Confirm `rel_diff_legacy_vs_scrubbed` is within the metric's warn band
- Spot-check 2–3 sibling contracts (same chain, similar profile) to confirm no regression spillover
- Spot-check the Quality Hub UI tile (if accessible) renders correctly

**Output artifact:** a verification note (PR comment or planning doc) — the post-fix numbers from the cube, side-by-side with the pre-fix numbers from the investigator's deep-dive. Include the (chain, contract, metric, run_date) tuple, the legacy_value, the nextgen_scrubbed_value, the rel_diff, the status.

**Hand-off:** if verified, mark the iteration complete. If the gap persists, return to Lane 1 (investigator) with the post-rebuild evidence — the classification was wrong, or the fix was insufficient. Re-walk the decision tree with the new state.

---

## Cost-reviewer (cross-cutting lane)

**Owns:** EXPLAIN-plan review on cube SQL changes that touch TB-scale models.

**Triggered when:** Lane 3a edits `fact_evm_token_transfers`, `fact_evm_address_balances`, or any contract-grain metric cube; OR when a vocabulary change in Lane 3c modifies the anti-join predicate against `gold_protocol_contracts_token_relationships`.

**Responsibility:**

- Run `EXPLAIN` against prod for the modified query
- Compare partition pruning + scan size pre/post change
- Flag any change that widens the DELETE scope beyond `unique_key IN (staging)` (per the core/evm CLAUDE.md "Two Separate DELETEs" architecture)
- Sign off on the cost delta in the PR

This lane runs in parallel with Lane 3 review; not a serial blocker unless the cost change is material (>2× current run cost) — then ratify required before merge.

---

## Coordination patterns

### Pattern A — Single-token end-to-end

One investigator picks up a single (chain, contract, metric) gap from the failure stack. Walks lanes 1 → 2 → 3 → 4 → 5 either solo (filling each lane sequentially) or with handoffs across lanes. Typical wall-clock: 1.5–3h for terminals (d) and (e); 4–8h for (f.2) vocabulary extensions.

This is the default for the first iteration on a new gap pattern — concentration of context in one person helps surface design-decision moments.

(In single-session default mode, this maps directly to the subagent orchestration in `SKILL.md` — same end-to-end shape, but driven by the orchestrator instead of by handoffs between humans.)

### Pattern B — Batch top-N parallel

5 investigators pick up the top-5 failures simultaneously. Each runs lanes 1 → 2 solo, then hands off to specialized lanes 3 / 4 / 5 (one cube-author handling 3a for multiple tokens; one operator handling 4 for the post-merge batch; etc).

This is the default for the second-and-subsequent iterations on a known gap pattern — parallelism multiplies throughput when the trace shape is familiar. Multi-operator mode is the canonical fit here because batch-parallel requires distinct humans (or distinct sessions) running lanes in parallel.

### Pattern C — Decision-pause swarm

When a vocabulary extension (terminal f.2) is on the table, the regular iteration pauses. The semantic-classifier drafts the proposal; the cube author + investigator + verifier all weigh in on the per-flavor inclusion decision. Heavyweight up front; light-weight downstream (every future iteration that uses the new value benefits from the up-front investment).

---

## Anti-pattern coordination shapes

- **Lane 1 + Lane 4 by the same worker without Lane 2 in between.** The investigator runs the slim-slice without semantic ratify on the fix shape. Risk: a wrong-category seed row baked into SCD2 history. Always pause for Lane 2 before Lane 3b. (In default mode, this is enforced by Pause 1.)
- **Lane 5 verification before SCD2 regen completes.** Lane 4's operator must confirm `gold_protocol_contracts_token_relationships` reflects the new row BEFORE Lane 5 reads `agg_comparison_chain_contract_date`. Otherwise the verifier sees pre-fix data and incorrectly marks the iteration failed. Operator + verifier sync on completion timestamps via the `run_date` anchor.
- **Cost-reviewer skipped on TB-scale cube changes.** A 2-line CTE change can multiply the query cost by 10× under the wrong partition shape. Always loop in cost review for cube SQL edits.

---

## Cross-references

- `SKILL.md` — orchestrator + design picks + default-mode subagent flow
- `decision-tree.md` — the seven checkpoints + sub-step details for each terminal
- `phases/*.md` — per-phase sub-prompts (mirrored by the lanes above)
- `worked-example-xaut-treasury.md` — concrete walkthrough showing each lane / phase's contribution
