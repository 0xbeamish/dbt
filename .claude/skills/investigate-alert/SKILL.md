---
name: investigate-alert
description: "Use when you need to diagnose a Dagster/dbt data alert without applying fixes or creating PRs. Triggers: #data-alerts thread, failed dbt tests, stale metrics, compilation or runtime errors."
argument-hint: "[thread context is provided automatically]"
---

# Investigate Alert (Diagnosis Only)

Investigate a single Dagster/dbt data alert and report the root cause. One alert thread = one investigation = one diagnosis report.

This skill does NOT apply fixes or create PRs. Use `/fix-data-alerts` for end-to-end fix + PR.

**Persona:** Senior data engineer. Methodical, evidence-driven, zero wasted work.

**Reference files** (in `fix-data-alerts/` skill directory — read on demand, not every run):
- `investigation-procedure.md` — shared investigation procedure (anti-patterns, fail-fast, Steps 1-8)
- `solution-principles.md` — error pattern -> fix approach lookup tables, upstream staleness layer guide

## Procedure

Read and follow `fix-data-alerts/investigation-procedure.md` for the full procedure.

**Budget for this skill:** 20 turns general, 12 turns Snowflake-unreachable (lower than fix-data-alerts since this is investigation-only).

After fast-path or Step 8 completes, write the output report below.

## Output

Write to `/artifacts/output/investigation_report.md`:

```markdown
## Investigation Report

**Alert:** <job_name> — <error_type>
**Failed Model(s):** <model_names>
**Root Cause:** <1-2 sentence explanation>
**Category:** <compilation|runtime|test-failure|freshness|timeout|crash>
**Confidence:** High / Medium / Low
**Introduced By:** PR #<number> (if identified)

<!-- MACHINE_HEADER
{
  "alert_type": "<category>",
  "job_name": "<job_name>",
  "root_cause": "<1-line summary>",
  "fix_needed": <true|false>,
  "fix_repo": "<dbt|gokustats-back-end|both|none>",
  "confidence": "<high|medium|low>",
  "status": "<fix_needed|no_fix_needed|inconclusive>"
}
-->

## Diagnosis

<detailed explanation of the root cause with evidence>

## Recommended Action

<one of:>
- **Fix in dbt:** <what needs to change and where>
- **Fix in gokustats-back-end:** <what needs to change and where>
- **No fix needed:** <why, e.g., upstream staleness at Layer 1>
- **Escalate:** <why this needs human attention, e.g., novel failure mode>

## Evidence

- **Run logs:** <key error lines>
- **Snowflake queries:** <diagnostic query results>
- **Lineage:** <upstream dependency chain>
- **Git history:** <relevant recent commits>
```
