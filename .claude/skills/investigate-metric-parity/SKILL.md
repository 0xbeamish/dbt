---
name: investigate-metric-parity
description: Use when a Quality Hub comparison view shows a parity gap (legacy vs nextgen_scrubbed or vs nextgen_raw fails the warn/fail tolerance band) on one or more contracts, and you need to systematically iterate from gap → root cause → fix → verification. Covers logic gaps, dim-row gaps, categorization gaps, and seed-expansion fixes routed through the slim-slice iteration workflow.
---

# Investigate Metric Parity

Structured loop for resolving Quality Hub comparison-cube parity gaps. One iteration = one (chain, contract, metric) gap → root cause → fix → re-mat → verify.

The skill ships in **two modes**:

- **Default mode — subagent orchestration.** The main session is the orchestrator. It spawns five subagent personas (one per phase) via the `Agent` tool. Each persona runs in a fresh context with a narrow tool set, executes its phase, and returns a concise summary. The orchestrator synthesizes results, pauses at the two decision boundaries for user input, and fires the next phase. One user invocation runs end-to-end. This is the right mode for solo investigations.

- **Secondary mode — multi-operator handoffs.** Same 5-phase structure but each phase is owned by a different human operator with explicit handoffs between them. Use when a team has the lanes filled and parallelism across multiple iterations matters more than end-to-end single-session throughput. See `multi-operator-mode.md`.

**Persona (orchestrator):** Senior data engineer. Empirical, evidence-driven. Refuses symptom patches at the comparison-view layer when the gap is upstream. Manages the pipeline and makes the pause/fire decisions.

## Principles

This skill operates under three load-bearing assumptions about ownership and direction of fit. These shape every classification decision and every fix-shape recommendation; calling them out up front so downstream decisions stay aligned.

1. **The data side is the source of truth on what's correct.** The Quality Hub comparison surface — the column names, the source values, the parity verdicts — reflects empirical correctness derived from upstream sources. Downstream consumers (the Quality Hub UI, external dashboards, embedded reports) adapt to the data layer's vocabulary, not the other way around. A classification that surfaces a value contradicting the current frontend state is not a frontend problem to defer to; it's the empirical truth to which the frontend will adapt.

2. **Empirical correctness beats migration ergonomics.** When a vocabulary refresh or value rename improves correctness (e.g. expanding an abbreviation, splitting an overloaded category, retiring a misleading alias), the new form lands at the data layer even if downstream consumers have to re-deploy. The skill's Author persona implements the empirical truth; the Operator's re-mat propagates it; the Verifier confirms it. Migration of downstream consumers is filed separately and routed to the consumer team — not held against the data-layer change.

3. **Future-fluid vocabulary.** New terminology emerges from real classifications. When a contract-type pattern appears that doesn't fit the existing enum (decision-tree terminal f.2), the right move is to extend the vocabulary, not to overload an existing value. Resist the impulse to avoid the heavyweight vocabulary-extension PR by shoehorning a misleading category — the SCD2 history carries the chosen value into every downstream consumer for the retention window; shoehorning multiplies the cost across consumers and across time.

These principles compose with the conservative pause-point discipline (see Pause 1 + Pause 2 below): empirical correctness is the *goal*; the pause-points are the *governance* — a human engineer signs off on the classification and the PR before either lands in production. Empirical truth + human ratify, not auto-action without judgment.

**Reference files** (read on demand, not every run):

- `decision-tree.md` — the seven gap-classification checkpoints (a–g) plus the re-seed and SCD2-regen sub-steps. The semantic-classifier persona consumes this file; the orchestrator references it when synthesizing results.
- `phases/investigator.md` — Phase 1 sub-prompt. Pull empirical state, classify gap shape.
- `phases/semantic-classifier.md` — Phase 2 sub-prompt. Walk legacy + nextgen paths, identify root-cause flavor, recommend fix.
- `phases/researcher.md` — Phase 2.5 sub-prompt (conditional). Fires when Phase 2 flags `needs external research`. Finds + corroborates an external artifact (address, cgid, label) via on-chain precedent + codebase precedent + external transparency docs.
- `phases/author.md` — Phase 3 sub-prompt. Edit seed/SQL/macro, open PR.
- `phases/operator.md` — Phase 4 sub-prompt. Run slim-slice re-mat, capture run report.
- `phases/verifier.md` — Phase 5 sub-prompt. Query Quality Hub for delta closure, return verdict.
- `multi-operator-mode.md` — secondary mode for team-driven flows.
- `worked-example-xaut-treasury.md` — canonical walkthrough: treasury custodian holding ~115k tokens missing from the crosswalk caused a +16.2% supply gap. End-to-end with embedded artifacts.

---

## When to use

- A Quality Hub comparison view (`vw_comparison_stablecoin_*`, `agg_comparison_chain_contract_date`) shows a `fail` or `warn` status on one or more contracts on the headline `status_legacy_vs_scrubbed` or diagnostic `status_legacy_vs_raw` axes.
- Multiple contracts are in the failure stack and need batch iteration (top-N by `rel_diff_legacy_vs_scrubbed` desc).
- An analyst surfaces a per-token discrepancy in the Quality Hub UI that needs root-cause + fix.
- After a vocabulary / cube refresh PR, a smoke pass over the Quality Hub surface to catch regressions.

## When NOT to use

- The gap is at Layer 1 (external source — chain RPC, third-party API, exchange feed). Escalate to the upstream source owner instead — this skill cannot fix data that's wrong before it lands in the warehouse.
- The gap is a Layer 2 ingestion pipeline issue (Dagster job failure, Bronze extractor regression). Use `/fix-data-alerts` instead.
- The gap is a known semantic-difference that has been ratified (e.g. `_scrubbed` flavor intentionally excludes the `reserve_address_exclusion` umbrella — treasury / bridge / peg_stability_mechanism / premint — that legacy doesn't zero on non-ETH chains). Documented in `documentation/metrics/flavors/scrubbed.md`.

---

## Orchestration flow (default mode)

The orchestrator runs five phases. Two pause-points; three auto-fires.

```
                                   ┌─────────────────────────────┐
                                   │  Phase 1: Investigator      │
                                   │  • pull rows from cube      │
                                   │  • classify gap shape       │
                                   │  • return findings + shape  │
                                   └──────────────┬──────────────┘
                                                  │
                                   ┌──────────────▼──────────────┐
                                   │  Phase 2: Semantic-class.   │
                                   │  • walk legacy + nx paths   │
                                   │  • classify root-cause      │
                                   │  • recommend fix shape      │
                                   │  • return classification    │
                                   │  • may flag: needs research │
                                   └──────────────┬──────────────┘
                                                  │
                              (if Phase 2 flagged needs-research)
                                                  │
                                   ┌──────────────▼──────────────┐
                                   │  Phase 2.5: Researcher      │
                                   │  (conditional fire)         │
                                   │  • on-chain precedent       │
                                   │  • codebase precedent       │
                                   │  • external transparency    │
                                   │  • return artifact + ≥2 src │
                                   └──────────────┬──────────────┘
                                                  │
                                   ⏸  PAUSE 1: orchestrator surfaces
                                       classification + recommendation
                                       (+ researched artifact if any)
                                       to user; awaits ratify.
                                                  │
                                   ┌──────────────▼──────────────┐
                                   │  Phase 3: Author            │
                                   │  • edit seed/SQL/macro      │
                                   │  • open PR                  │
                                   │  • return PR url + diff     │
                                   └──────────────┬──────────────┘
                                                  │
                                   ⏸  PAUSE 2: orchestrator surfaces
                                       PR + post-merge plan to user;
                                       awaits merge confirmation.
                                                  │
                                   ┌──────────────▼──────────────┐
                                   │  Phase 4: Operator          │
                                   │  • re-seed                  │
                                   │  • SCD2 regen               │
                                   │  • slim-slice cube re-mat   │
                                   │  • Quality Hub SSOT regen   │
                                   │  • return run report        │
                                   └──────────────┬──────────────┘
                                                  │
                                   ┌──────────────▼──────────────┐
                                   │  Phase 5: Verifier          │
                                   │  • query Quality Hub state  │
                                   │  • compare to pre-fix       │
                                   │  • spot-check siblings      │
                                   │  • return verdict           │
                                   └──────────────┬──────────────┘
                                                  │
                                                  ▼
                                              Iteration closed
```

### Pause points (conservative discipline)

- **Pause 1** — after Phase 2. The classification determines whether the fix is logic / dim-row / categorization / universe-expansion (see `decision-tree.md` terminals d/e/f.1/f.2/g). Each branch is a different file edit. Surface the recommended terminal + the proposed seed value / macro change to the user. Wait for explicit ratify before firing Phase 3.

- **Pause 2** — after Phase 3. The PR has been opened but the change touches real production data (a seed row in SCD2 history, a macro that affects every consumer). Surface the PR url + the post-merge command sequence. Wait for explicit merge confirmation before firing Phase 4.

### Auto-fires

- Phase 1 → Phase 2 (Investigator's classification feeds directly into the path-walk; no decision pending).
- Phase 2 → Phase 2.5 (conditional, only when Phase 2 returns `needs external research`). The orchestrator inspects the Phase 2 return for the flag; if present, spawns the Researcher persona before reaching Pause 1. If absent, the orchestrator goes straight to Pause 1.
- Phase 4 → Phase 5 (the verifier can't run until the operator's re-mat is complete; the operator's run report is the trigger).

### Subagent dispatch shape

Each phase fires as:

```
Agent({
  description: "<phase> for <chain>/<contract>/<metric>",
  prompt: <contents of phases/<phase>.md plus iteration-specific context>,
  subagent_type: "general-purpose"
})
```

The persona file content is the sub-prompt. The orchestrator prepends iteration-specific context (the (chain, contract, metric) tuple, references to prior-phase findings) before passing to the subagent. Phase prompts already constrain their tool use; the orchestrator doesn't pass tool restrictions through `Agent` (the persona file dictates).

---

## Phase summary

| Phase | Persona | Fire | Allowed tools | Returns |
|---|---|---|---|---|
| 1 | Investigator (`phases/investigator.md`) | always | Read, Grep, Bash (read-only SQL) | Top-N failing tuples + gap-shape classification (which metric, which axis, magnitude, recency) |
| 2 | Semantic-classifier (`phases/semantic-classifier.md`) | always | Read, Grep, Bash (read-only SQL) | Trace doc + terminal classification (d/e/f.1/f.2/g) + recommended fix shape with specific values; may flag `needs external research` |
| 2.5 | Researcher (`phases/researcher.md`) | conditional (Phase 2 flagged) | Read, Grep, Bash (read-only SQL), WebSearch, WebFetch | Recommended artifact value + ≥2 corroborating sources + magnitude check |
| 3 | Author (`phases/author.md`) | always | Read, Grep, Bash, Write, Edit | PR url + diff summary + post-merge command sequence |
| 4 | Operator (`phases/operator.md`) | always | Read, Grep, Bash, Write | Per-step run report (commands executed, wall-clock, warehouse, credits, exit codes) |
| 5 | Verifier (`phases/verifier.md`) | always | Read, Grep, Bash (read-only SQL) | Post-fix Quality Hub state + verdict (pass / fail / regression-suspected) |

See the individual persona files for full scope, success criteria, and return format.

---

## Design decisions (F1–F5)

Five forks were surfaced during skill design. Picks below; rationale captured in the section that follows.

| Fork | Pick | Why |
|---|---|---|
| **F1** loop shape | **Pipeline** (multi-phase, sequential within iteration; multiple iterations parallelizable) | 5 distinct phases per iteration; clean separation of concerns; subagent personas isolate context per phase. Serial /loop would entangle phases in one context. |
| **F2** auto-action threshold | **Conservative** | Two explicit pause-points (post-Phase 2 classification, post-Phase 3 PR). Dim-seed changes touch real production data via SCD2 history; aggressive auto-action would risk false-positive seed entries that propagate through SCD2 retention. |
| **F3** iteration trigger | **Batch top-N** (default N=5) | Per-token but parallelizable across iterations. Top-N by `rel_diff_legacy_vs_scrubbed` desc focuses on highest-impact gaps. Full-sweep mode is too coarse for the long-tail; manual per-token is too slow when the failure stack is 5+ deep. |
| **F4** decision-surface depth | **Decision-pause** at Phases 2 + 3 | The classification routes to a different fix shape per terminal. Surfacing the recommendation to the user at Phase 2 lets the user redirect before any code is written. The Phase 3 pause lets the user merge the PR (or not) before any prod re-mat fires. |
| **F5** loop termination | **Quota-bounded** (top-N + escalation) | Iteration count is the natural budget unit. Escalation trigger (3 consecutive ratify-pending iterations) catches systemic blockers without burning the queue. Time-bounded would cut iterations mid-Phase-4; quality-bounded would never terminate if a tail of partial-coverage gaps remains. |

### Why these picks together

The conservative + decision-pause + pipeline combination optimizes for **correctness and parallelism** at the cost of slightly higher coordination overhead. The XAUt-treasury walkthrough validates this — the classification (dim-row gap, step e) was identifiable in minutes from the trace, but the fix required semantic ratify on `relationship_type`, seed authorship, slim-slice re-run, and verification. Pipelining those four phases ran each in ~30 min wall-clock for ~2h total — vs a serial single-context shape that would have taken 2–3× longer with the same fix quality.

Aggressive + full-sweep would have shipped faster on the first iteration but accumulated false positives across the long tail. Quality of seed entries is load-bearing for the SCD2 history — a wrong relationship_type baked into the dim ripples through every consumer for the SCD2 retention window.

### Why subagent orchestration vs single-context iteration

Two reasons.

1. **Context isolation.** Each phase has a narrow tool surface and focused scope. The Investigator persona reads cube rows and classifies; it doesn't need (and shouldn't touch) seed-edit context. Spawning a fresh subagent per phase keeps the orchestrator's main context lean — the orchestrator only sees the concise summary returned by each phase, not the dozens of intermediate queries the subagent ran.

2. **Tool-set narrowing.** Read-only phases (Investigator, Semantic-classifier, Verifier) don't get Write/Edit tools. The Author phase does. This is a safety boundary: a Verifier subagent that hallucinates a code change can't actually write to disk. Each persona's tool allowlist is enforced at the persona-file level.

The cost is one Agent dispatch per phase (5 per iteration) instead of all-in-one-context execution. Acceptable for a workflow that the parent operator wants to be able to interrupt and redirect at the two pause-points.

---

## Cross-references

- Slim-slice runbook (Phase 4 re-mat path): `nextgen_dbt/models/metrics/CLAUDE.md` (chain-wide catch-up vs slim slice decision table + 5-command worked example)
- Detection bridge pattern (how `fully_backfill_contracts` propagates through cubes): `nextgen_dbt/models/core/evm/CLAUDE.md` "Detection Bridge Pattern"
- Crosswalk + relationship_type vocabulary: `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md`
- SCD2 retire-flag pattern (relevant when seed rows need retirement vs add): `nextgen_dbt/models/dimensions/CLAUDE.md`
- `_scrubbed` flavor methodology: `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`
- Quality Hub vocabulary (legacy / scrubbed / raw / external): `nextgen_dbt/models/quality_hub/migration_validation/CLAUDE.md`
- Sibling skill — `/fix-data-alerts` for Layer 1–2 alerts that should NOT be routed through this skill
