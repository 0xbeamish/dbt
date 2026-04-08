---
name: create-scheduled-skill
description: "Use when a user schedules a raw prompt and wants it crystallized into a structured SKILL.md with phases, verification, anti-patterns, output templates, and feedback prompts. Receives raw_prompt, repo, and schedule_id as arguments."
---

# Create Scheduled Skill

Crystallize a raw scheduled prompt into a proper SKILL.md file using the writing-skills TDD methodology (RED/GREEN/REFACTOR). The resulting skill will be discoverable by Milo's sandbox skill scanner and produce structured output compatible with the RLHF feedback loop.

## Inputs

| Argument | Required | Description |
|----------|----------|-------------|
| `raw_prompt` | Yes | The user's original scheduled prompt (e.g., "Triage overnight data alert failures") |
| `schedule_id` | Yes | The schedule ID from the scheduler (e.g., `sched_abc12345`) — embedded in the skill's MACHINE_HEADER output |

All created skills live in the dbt repo at `.claude/skills/<skill-name>/`.

## Fail-Fast Rules

Check these before doing any work. If any fail, stop immediately and report the error.

### 1. Raw prompt must be provided

If `raw_prompt` is empty or missing, stop:
```
## Cannot Create Skill
**Reason:** No raw prompt provided. Cannot derive a skill without knowing what it should do.
**Action needed:** Re-run with the raw prompt text.
```

### 2. Schedule ID must be provided

If `schedule_id` is missing, stop:
```
## Cannot Create Skill
**Reason:** No schedule_id provided. The MACHINE_HEADER requires this to finalize the schedule.
**Action needed:** Re-run with --schedule-id.
```

## Procedure

Follow these steps exactly in order.

### Step 1: Derive Skill Identity

From the `raw_prompt`, derive:

1. **Skill name** (kebab-case): Convert the prompt's core action into a short kebab-case identifier.
   - "Triage overnight data alert failures" -> `triage-overnight-failures`
   - "Check stablecoin flow anomalies" -> `check-stablecoin-anomalies`
   - "Reconcile dbt test results" -> `reconcile-dbt-tests`
   - Keep it under 40 characters. Strip filler words (the, a, an, for, of).

2. **Description** (starts with "Use when..."): Write a single sentence describing when this skill should be triggered. Must be under 500 characters. Focus on triggering conditions only, NOT the workflow.
   - Good: `"Use when overnight data alert failures need triaging at the start of the business day."`
   - Bad: `"Triages data alerts by reading Slack threads, diagnosing root causes, and creating PRs."` (describes workflow, not trigger)

3. **Target directory**: `.claude/skills/<skill-name>/` in this repo.

### Step 2: Check for Existing Skills

Before creating a new skill, scan for existing skills that already cover this task:

```bash
ls .claude/skills/
```

For each existing skill, read its `SKILL.md` frontmatter and compare:
1. **Name overlap** — does an existing skill name share keywords with the derived name?
2. **Description overlap** — does an existing skill's "Use when..." description cover the same triggering conditions?

If a strong match is found, **stop and report**:
```markdown
<!-- MACHINE_HEADER
{
  "skill": "<existing-skill-name>",
  "schedule_id": "<schedule_id>",
  "status": "existing_skill_found",
  "confidence": "high"
}
-->
## Existing Skill Found

**Matching skill:** `/<existing-skill-name>`
**Description:** <existing skill description>
**Raw prompt:** <raw_prompt>

The existing skill already covers this task. The schedule will be linked to it.

---
Was this the right match? Reply if you'd like a different skill created instead.
```

This allows `finalize_skill_schedule` to link the schedule to the existing skill without creating a duplicate.

If no match is found, proceed to Step 3.

### Step 3: Baseline Observation (RED)

Run the raw prompt against the target repo to observe what Claude does naturally without a skill. This is the RED phase of TDD — see what breaks.

1. **Mental simulation**: Reason through what an unstructured Claude session would do with this prompt:
   - What context would it need to gather?
   - What tools would it reach for?
   - What would it likely miss or do wrong?
   - Where would it waste time or go off-track?

2. **Identify gaps** — catalog the specific problems:
   - **Missing context**: What data/files/state does the task need that Claude wouldn't know to check?
   - **Wrong ordering**: What steps would Claude do out of order?
   - **No verification**: Where would Claude claim success without proof?
   - **No guardrails**: What dangerous or wasteful actions might Claude take?
   - **Missing output structure**: Would Claude produce a useful, parseable output?

3. **Document at least 3 specific gaps**. These become the basis for the skill's phases and anti-patterns.

### Step 4: Write SKILL.md (GREEN)

Create the skill file at `.claude/skills/<skill-name>/SKILL.md` with the following structure. Every section is required.

#### 4a. Frontmatter

```yaml
---
name: <skill-name>
description: "<Use when... description>"
---
```

#### 4b. Title and Overview

```markdown
# <Skill Title>

<1-2 sentence overview of what the skill does and its value.>
```

#### 4c. Fail-Fast Rules

At least ONE precondition check that prevents wasted work. Common patterns:
- Required input files exist
- Required services are reachable (Snowflake, APIs, etc.)
- Required context is available (Slack thread, error logs, etc.)
- Budget/turn limits to prevent runaway investigation

Format each as a numbered rule with a check command and a stop message.

#### 4d. Procedure

Organize the task into phases. Use this three-phase structure as a baseline, adding phases if the task demands it:

**Phase 1: Gather Context**
- What data/files/state to read before acting
- What to extract from the inputs
- What diagnostic checks to run

**Phase 2: Execute**
- The core work of the skill
- Step-by-step instructions with specific commands/tools
- Decision points with clear branching logic

**Phase 3: Verify**
- How to prove the work is correct
- Specific validation commands to run
- What "done" looks like

#### 4e. Anti-Patterns

At least ONE anti-pattern derived from the baseline observation (Step 2). Format:

```markdown
## Anti-Patterns

These approaches have caused problems. Do NOT use them:

- **<Anti-pattern name>** — <Why it's wrong and what to do instead.>
```

#### 4f. Output Template

The output template MUST include both a MACHINE_HEADER and a feedback prompt:

```markdown
## Output Template

Write the skill output to `/artifacts/output/<skill_name>_summary.md` using this structure:

### MACHINE_HEADER

The output MUST include an HTML comment block that Milo's bot.py can parse:

\```
<!-- MACHINE_HEADER
{
  "skill": "<skill-name>",
  "schedule_id": "<schedule_id from input>",
  "status": "success | partial | failed",
  "confidence": "high | medium | low"
}
-->
\```

### Human-Readable Summary

<Skill-specific summary sections go here. Define what sections the skill should output.>

### Feedback Prompt

End every output with this block:

\```
---
Was this output helpful? Reply in this thread with corrections or feedback.
Your reply will be processed by /user-feedback to improve this skill.
\```
```

### Step 5: Verify the Skill (REFACTOR)

After writing the SKILL.md, verify it:

1. **Frontmatter validation**:
   - `name` contains only lowercase letters, numbers, and hyphens
   - `description` starts with "Use when"
   - `description` is under 500 characters

2. **Required sections present**:
   - [ ] Fail-Fast Rules (at least 1)
   - [ ] Procedure with phases (at least Gather/Execute/Verify)
   - [ ] Anti-Patterns (at least 1)
   - [ ] Output Template with MACHINE_HEADER
   - [ ] Output Template with feedback prompt

3. **MACHINE_HEADER format**:
   - Contains `skill` field matching the skill name
   - Contains `schedule_id` field
   - Contains `status` field
   - Valid JSON structure

4. **Read the file back** and check for:
   - Placeholder text left unfilled (brackets, TODOs)
   - Generic instructions that don't reference the actual task
   - Missing context that the raw prompt implies

If any check fails, fix the issue before proceeding.

### Step 6: Commit and Push

1. Create a feature branch:
   ```bash
   git checkout -b feat/skill-<skill-name>
   ```

2. Stage and commit:
   ```bash
   git add .claude/skills/<skill-name>/SKILL.md
   git commit -m "feat(skills): add <skill-name> skill

   Crystallized from scheduled prompt: <raw_prompt>
   Schedule ID: <schedule_id>"
   ```

3. Push and create PR:
   ```bash
   git push -u origin feat/skill-<skill-name>
   gh pr create --repo Artemis-xyz/dbt --title "feat(skills): add <skill-name> skill" --body "## Summary

   Crystallized the scheduled prompt into a structured skill:
   - **Raw prompt:** <raw_prompt>
   - **Schedule ID:** <schedule_id>
   - **Skill name:** <skill-name>

   ## Sections
   - Fail-fast rules
   - Phased procedure (Gather/Execute/Verify)
   - Anti-patterns from baseline observation
   - Output template with MACHINE_HEADER and feedback prompt

   ## Test plan
   - [ ] Run the skill manually and verify structured output
   - [ ] Verify MACHINE_HEADER is parseable JSON
   - [ ] Verify feedback prompt is present in output
   "
   ```

### Step 7: Report Back

Write a summary to `/artifacts/output/skill_creation_summary.md`:

```markdown
<!-- MACHINE_HEADER
{
  "skill": "<skill-name>",
  "schedule_id": "<schedule_id>",
  "status": "success",
  "confidence": "high"
}
-->
## Skill Created

**Skill:** <skill-name>
**Path:** .claude/skills/<skill-name>/SKILL.md
**PR:** <pr_url>
**Schedule ID:** <schedule_id>

### Baseline Gaps Addressed
- <gap 1>
- <gap 2>
- <gap 3>

### Anti-Patterns Captured
- <anti-pattern 1>

### Next Steps
- Review and merge the PR
- The schedule will be finalized automatically when Milo parses the MACHINE_HEADER

---
Was this output helpful? Reply in this thread with corrections or feedback.
Your reply will be processed by /user-feedback to improve this skill.
```

## Anti-Patterns

These approaches have caused problems when creating skills. Do NOT use them:

- **Writing vague procedures** -- Every step must have a concrete action (a command to run, a file to read, a check to perform). "Investigate the issue" is not a step. "Read the stdout file and grep for ERROR lines" is a step.
- **Skipping the baseline observation** -- The RED phase exists for a reason. Without observing what Claude does wrong naturally, the skill will miss the actual gaps and just restate what Claude already knows.
- **Omitting the MACHINE_HEADER** -- Every skill created by this meta-skill MUST produce parseable output. Without the MACHINE_HEADER, Milo's bot.py cannot finalize the schedule, and the automation chain breaks.
- **Writing "Use when..." descriptions that describe workflow** -- The description is for skill discovery/matching, not documentation. It should describe the trigger condition ("Use when overnight alerts need triaging"), not the procedure ("Reads Slack threads and creates PRs").
- **Creating skills without anti-patterns** -- Every task has failure modes. If you can't identify at least one, you didn't do the baseline observation properly.
- **Leaving placeholder text** -- `[TODO]`, `<fill in>`, `[your text here]` — if it's in the output, you didn't finish the job.
