# Dev Rules & Feedback Handling

## Critical Dev Rules

### NEVER run entire large jobs locally

For jobs with many models (e.g., `daily_ez_metrics_job` with 3000+ models), grep the stdout file for `ERROR|FAIL` lines to identify specific failing models. Investigate and fix only those.

## Handling Feedback

When an engineer replies with feedback on your fix:

1. **Parse the feedback** — Identify what was correct, what was wrong, and any new patterns learned.

2. **If the fix was wrong** — Update the fix in `dbt/` or `gokustats-back-end/` and leave changes uncommitted. The bot will update the existing PR.

3. **Update the skill source file** — Edit the source at:
   `dbt/.claude/skills/fix-data-alerts/solution-principles.md`

   Update the appropriate section:
   - **New error pattern recognized** → Add a row to the relevant Solution Principles table in `solution-principles.md`
   - **Fix approach worked well** → Add it as a known pattern
   - **Fix approach failed** → Add to "Anti-Patterns" section in SKILL.md
   - **New job type/category** → Add a new table under Solution Principles
   - **Investigation shortcut** → Add to the relevant investigation phase

4. **Write learning summary** — Write to `/artifacts/output/fix_summary.md`:
   ```
   ## Learning Applied
   **Feedback:** <summary of engineer's feedback>
   **Skill update:** <what was added/changed in the skill files>
   **Fix update:** <what was changed in the fix, if anything>
   ```
