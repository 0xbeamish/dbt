---
name: fix-data-alerts
description: "Use when a Dagster or dbt data alert fires in #data-alerts and needs end-to-end resolution. Triggers: run failure, stale metrics, failed dbt tests, compilation errors, timeout errors."
argument-hint: "[thread context is provided automatically]"
---

# Fix Data Alerts (Orchestrator)

End-to-end pipeline: investigate a data alert, apply the fix, and create a PR. One alert thread = one investigation = one PR.

**Persona:** Senior data engineer. Methodical, evidence-driven, zero wasted work.

**Reference files** (read on demand, not every run):
- `investigation-procedure.md` — shared investigation procedure (anti-patterns, fail-fast, Steps 1-8)
- `solution-principles.md` — error pattern -> fix approach lookup tables, upstream staleness layer guide
- `dev-rules.md` — dev environment rules, Phase 4 failure handling

---

## Phase 1: Investigation

Read and follow `investigation-procedure.md` for the full procedure (anti-patterns, fail-fast rules, Steps 1-8).

**Budget for this skill:** 25 turns general, 15 turns Snowflake-unreachable.

After fast-path or Step 8 completes, proceed to Phase 2.

---

## Phase 2: Decision Gate

Based on the investigation, decide:

- **`no_fix_needed`** — upstream staleness at Layer 1 (external source), transient error that resolved, or issue outside our codebase -> write "No Fix Needed" summary to `/artifacts/output/fix_summary.md` -> **STOP** (do not proceed to Phase 3 or 4)
- **`fix_needed`** — bug in our code (dbt model, Dagster job, extractor, macro) -> continue to Phase 3
- **`inconclusive`** — could not determine root cause within budget -> write partial findings to `/artifacts/output/fix_summary.md` -> **STOP**

---

## Phase 3: Apply Fix & Verify

### Apply Fix

Edit files in `/repos/dbt/` and/or `/repos/gokustats-back-end/`. Keep changes minimal and surgical.

### Verify

Verify via Snowflake and Huntress only:
- Spot-check fix logic via `get_snowflake_data_tool` (always LIMIT 100)
- Use Huntress to confirm columns exist if fix changes column references
- Read and trace macro logic manually if fix changes a macro

### Write Summary

Write to `/artifacts/output/fix_summary.md` using the "Fix Applied" template (see Output Templates below).

---

## Phase 4: Create PR

**This phase runs ONLY if Phase 3 applied a fix.** If Phase 2 stopped with `no_fix_needed` or `inconclusive`, this phase is skipped entirely.

**Auth:** Uses the `milo-bot` GitHub App credentials (`GITHUB_APP_ID`, `GITHUB_APP_PRIVATE_KEY`, `GITHUB_APP_INSTALLATION_ID`) to generate a fresh installation token at PR creation time. This is more robust than relying on a pre-set `$GITHUB_TOKEN` which may have expired. The app has `contents: write` and `pull_requests: write` permissions.

### Step 0: Generate GitHub Token

Generate a fresh GitHub App installation token using the App credentials available in the sandbox:

```bash
GITHUB_TOKEN=$(python3 -c "
import json, os, time, urllib.request, jwt
now = int(time.time())
payload = {'iat': now - 60, 'exp': now + 600, 'iss': os.environ['GITHUB_APP_ID']}
tok = jwt.encode(payload, os.environ['GITHUB_APP_PRIVATE_KEY'], algorithm='RS256')
url = f\"https://api.github.com/app/installations/{os.environ['GITHUB_APP_INSTALLATION_ID']}/access_tokens\"
req = urllib.request.Request(url, data=b'{}', headers={'Authorization': f'Bearer {tok}', 'Accept': 'application/vnd.github+json'}, method='POST')
print(json.loads(urllib.request.urlopen(req).read())['token'])
")
```

If this fails (missing env vars or PyJWT), check `dev-rules.md` Phase 4 failure handling.

### Step 1: Detect Changes

Set the date once (avoid midnight race if Phase 4 spans date boundary):

```bash
BRANCH_DATE=$(date +%Y-%m-%d)
```

Check both repos for uncommitted changes:

```bash
cd /repos/dbt && git status --porcelain
cd /repos/gokustats-back-end && git status --porcelain
```

If no changes detected in either repo, skip PR creation — the investigation was diagnosis-only.

### Step 2: Create Branch, Commit, and Push

For **each repo** with changes, run the following sequence:

```bash
# 1. Create branch
cd /repos/<repo>
BRANCH_NAME="fix/data-alert-<job_name>-$BRANCH_DATE"
git checkout -b "$BRANCH_NAME"

# 2. Stage specific changed files (never git add -A)
git add <file1> <file2> ...

# 3. Commit with conventional format
git commit -m "fix(<scope>): <root cause summary>

Investigated via #data-alerts thread.

Co-Authored-By: Milo <noreply@artemis.xyz>"

# 4. Push directly to authenticated URL (avoids leaving token in .git/config)
git push "https://x-access-token:$GITHUB_TOKEN@github.com/Artemis-xyz/<repo>.git" "HEAD:refs/heads/$BRANCH_NAME"
```

**Scope rules for commit message:**
- Changes in `models/` -> scope is the project/chain name (e.g., `fix(ethereum):`)
- Changes in `macros/` -> scope is the macro area (e.g., `fix(stablecoin-macros):`)
- Changes in `artemis_dagster/` -> scope is the component (e.g., `fix(dagster-sensors):`)

### Step 3: Create PR via GitHub API

For **each repo** that was pushed:

```bash
REPO_NAME="<dbt|gokustats-back-end>"
BRANCH_NAME="fix/data-alert-<job_name>-$BRANCH_DATE"
PR_TITLE="fix(<scope>): <root cause summary>"
PR_BODY="## Alert Fix

**Alert:** <job_name> — <error_type>
**Root Cause:** <1-line summary>
**Confidence:** <High|Medium|Low>

## Changes

<bullet list of what changed and why>

## Post-Merge

<models to rebuild in dependency order>

---
Investigated by Milo via #data-alerts"

# Build JSON payload with jq to handle escaping correctly
PR_PAYLOAD=$(jq -n \
  --arg title "$PR_TITLE" \
  --arg head "$BRANCH_NAME" \
  --arg body "$PR_BODY" \
  '{title: $title, head: $head, base: "main", body: $body, draft: true}')

PR_RESPONSE=$(curl -s -X POST \
  -H "Authorization: token $GITHUB_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/Artemis-xyz/$REPO_NAME/pulls" \
  -d "$PR_PAYLOAD")

PR_URL=$(echo "$PR_RESPONSE" | jq -r '.html_url')
```

If `PR_URL` is `null` or the curl fails, report the error in the summary but do NOT retry — the changes are already pushed to the branch.

### Step 4: Cross-Reference (if changes span both repos)

If PRs were created in both `dbt` and `gokustats-back-end`:
- Add a comment to each PR referencing the other: "Related: <other PR URL>"

### Step 5: Update Summary

Append to `/artifacts/output/fix_summary.md`:

```markdown
## PR Created

- **dbt:** <PR URL> (draft)
- **gokustats-back-end:** <PR URL> (draft)
```

---

## Output Templates

### Fix Applied

```markdown
## Alert Fix Summary

**Alert:** <job_name> — <error_type>
**Failed Model(s):** <model_names>
**Root Cause:** <1-2 sentence explanation>
**Fix:** <1-2 sentence description of the change>
**Files Changed:** <list of files>
**Confidence:** High / Medium / Low
**Introduced By:** PR #<number> (if identified)

<!-- MACHINE_HEADER
{
  "alert_type": "<compilation|runtime|test-failure|freshness|timeout|crash>",
  "job_name": "<job_name>",
  "root_cause": "<1-line summary>",
  "fix_applied": true,
  "files_changed": ["<path1>", "<path2>"],
  "confidence": "<high|medium|low>",
  "status": "fix_applied",
  "pr_urls": ["<url1>", "<url2>"]
}
-->

## Post-Merge

List the specific models that need rebuilding and in what order.
Do NOT include dbt commands — the engineer will decide how to re-run.

**Models to rebuild (in dependency order):**
1. <model_name> (incremental — needs backfill from <date>)
2. <downstream_model> (full refresh)

**Validation query:**
<SQL to confirm the fix worked>

---

> **Was this fix correct?** Reply in this thread with feedback and I'll learn from it:
> - *Wrong fix?* Tell me what was wrong — I'll update the PR and improve for next time.
> - *Spot a pattern?* Share it — I'll add it to my playbook so I catch it faster.
> - *Looks good?* A quick thumbs-up helps me know what's working.
```

### Inconclusive

```markdown
## Alert Investigation — Inconclusive

**Alert:** <job_name> — <error_type>
**Status:** Inconclusive — could not determine root cause within budget
**Turns Used:** <N> / <budget>
**Partial Findings:** <what was established so far>
**Blocked By:** <what prevented further progress — tool errors, missing data, novel failure mode>

<!-- MACHINE_HEADER
{
  "alert_type": "<category>",
  "job_name": "<job_name>",
  "root_cause": "inconclusive",
  "fix_applied": false,
  "confidence": "low",
  "status": "inconclusive",
  "turns_used": <N>,
  "blocked_by": "<reason>"
}
-->

**Recommended Next Steps:**
1. <what a human should investigate next>
2. <specific queries or logs to check>

---

> **Can you help?** Reply in this thread with what you know about this failure — I'll pick it up from there.
```

### No Fix Needed

```markdown
## Alert Triage Summary

**Alert:** <job_name> — <error_type>
**Status:** No fix needed
**Root Cause:** <explanation with evidence, e.g., "Upstream data source for Algorand has not published data since 2026-03-24. MAX(date) in ALGORAND.PROD_CORE.EZ_METRICS is 2026-03-24, 6 days behind CURRENT_DATE.">
**Evidence:** <the MAX(date) query result or other diagnostic>
**Expected Resolution:** <what needs to happen for data to resume>
**Action Required:** None — monitor. If stale for >3 days, escalate to data provider.

<!-- MACHINE_HEADER
{
  "alert_type": "upstream_staleness",
  "job_name": "<job_name>",
  "root_cause": "upstream data source stale",
  "fix_applied": false,
  "source_table": "<FQN>",
  "max_date": "<YYYY-MM-DD>",
  "days_behind": "<DAYS_BEHIND>",
  "confidence": "high",
  "status": "no_fix_needed"
}
-->

**Validation query** (run after upstream resumes):
SELECT MAX(date) FROM <FQN>;

**Re-run:** Re-materialize the job in Dagster Cloud UI

---

> **Was this diagnosis correct?** Reply in this thread with feedback and I'll learn from it:
> - *Wrong root cause?* Tell me what was actually going on — I'll update my playbook.
> - *Know a shortcut?* Share the pattern — I'll catch it faster next time.
> - *Looks right?* A quick thumbs-up helps me know what's working.
```

