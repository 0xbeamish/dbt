---
name: user-feedback
description: "Use when the user gives feedback on a skill's output — wrong fix, good pattern, new domain knowledge, or anti-pattern to avoid. Works with any skill."
argument-hint: "<skill-name>"
---

# User Feedback (RLHF Loop)

Process user feedback on a skill's prior output. Parse the feedback, correct the original work if needed, and update the skill's source files so the same mistake or pattern is handled better in future runs.

**Works with any skill** — not limited to a specific domain. The skill name is passed as an argument.

## Procedure

### Step 1: Identify the Skill

Resolve `<skill-name>` to its skill directory:

1. Search `.claude/skills/<skill-name>/SKILL.md` in the current repo
2. If not found, search `~/.claude/skills/<skill-name>/SKILL.md` (global)
3. If still not found, **stop**: "Skill `<skill-name>` not found. Available skills: <list directories in .claude/skills/>"

Read the skill's `SKILL.md` and scan the skill directory for reference files (e.g., `solution-principles.md`, `dev-rules.md`, pattern tables, anti-patterns sections).

### Step 2: Parse Feedback

Read the conversation/thread context to find:
- The skill's original output (fix summary, investigation report, etc.)
- The user's feedback message

Categorize the feedback:

| Category | Signal | Example |
|----------|--------|---------|
| `wrong_output` | "that's wrong", "the fix was incorrect", "this broke X" | Fix applied wrong model, misdiagnosed root cause |
| `correct_output` | "that worked", "good fix", confirming a non-obvious approach | Fix was right — capture the pattern for future use |
| `new_pattern` | "actually the way to handle this is...", "FYI when you see X it means Y" | User shares domain knowledge not in skill files |
| `anti_pattern` | "never do X", "don't use that approach", "that caused problems" | User identifies an approach to ban |

**Ambiguous feedback:** If feedback spans multiple categories (e.g., "the fix was mostly right but you should also do X"), apply all applicable categories in priority order: `wrong_output` > `anti_pattern` > `new_pattern` > `correct_output`.

### Step 3: Correct the Original Work (if `wrong_output`)

**Auth:** Generate a fresh GitHub App installation token before any git/API operations:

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

If the feedback indicates the skill's output was wrong and a PR/branch exists:

1. Find the existing branch from:
   - MACHINE_HEADER in the skill's output (`pr_urls`, branch name)
   - Thread context (PR link posted earlier)
   - Ask the user if neither is available

2. Check out the branch (verify it still exists — may have been merged/deleted):
   ```bash
   cd /repos/<repo>
   git fetch origin
   # Check if branch exists on remote
   if git ls-remote --exit-code origin <existing-branch> >/dev/null 2>&1; then
     git checkout <existing-branch>
   else
     # Branch was merged or deleted — create a follow-up branch
     git checkout -b "fix/followup-<skill-name>-$(date +%Y-%m-%d)"
   fi
   ```

3. Apply the correction based on the user's feedback.

4. Commit and push:
   ```bash
   git add <specific changed files>
   git commit -m "fix(<scope>): address feedback — <1-line summary>"
   BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD)
   git push "https://x-access-token:$GITHUB_TOKEN@github.com/Artemis-xyz/<repo>.git" "HEAD:refs/heads/$BRANCH_NAME"
   ```

If no branch/PR exists, apply the correction and create a new branch + PR following the same pattern as the skill's original PR creation flow.

### Step 4: Update Skill Source Files

**Always runs**, regardless of feedback category. This is the learning step.

Scan the skill directory to find the right file to update:

| What to update | Where to look |
|----------------|---------------|
| Error pattern -> fix mapping | Files named `*principles*`, `*patterns*`, `*solutions*` |
| Anti-patterns / banned approaches | `SKILL.md` anti-patterns section |
| Investigation shortcuts | `SKILL.md` procedure steps |
| New job/error categories | Pattern/principles files (add new table) |

Apply the appropriate update:

- **New pattern recognized** -> add a row to the relevant pattern table
- **Approach worked well** -> add as a known good pattern with brief context
- **Approach failed** -> add to anti-patterns with a "why" line explaining the failure mode:
  ```markdown
  - **<What not to do>** — <why it fails, what happened when it was tried>
  ```
- **New category/type** -> add a new section or table to the principles file
- **Investigation shortcut** -> add to the relevant procedure step

**Constraints:**
- Never delete existing patterns — only add, refine, or mark as superseded with a note
- If feedback contradicts an existing pattern, flag the conflict in the file with a comment rather than silently overwriting
- Keep updates minimal and surgical — don't rewrite sections that aren't relevant to the feedback

### Step 5: Commit Skill File Updates

If a PR branch exists from Step 3, commit skill updates to the same branch:
```bash
git add .claude/skills/<skill-name>/*.md .claude/skills/<skill-name>/**/*.md
git commit -m "chore(<skill-name>): update skill from feedback — <1-line summary>"
BRANCH_NAME=$(git rev-parse --abbrev-ref HEAD)
git push "https://x-access-token:$GITHUB_TOKEN@github.com/Artemis-xyz/<repo>.git" "HEAD:refs/heads/$BRANCH_NAME"
```

If no PR branch exists (e.g., `correct_output` or `new_pattern` with no code fix):
```bash
BRANCH="chore/user-feedback-<skill-name>-$(date +%Y-%m-%d)"
git checkout -b "$BRANCH"
git add .claude/skills/<skill-name>/*.md .claude/skills/<skill-name>/**/*.md
git commit -m "chore(<skill-name>): update skill from feedback — <1-line summary>"
git push "https://x-access-token:$GITHUB_TOKEN@github.com/Artemis-xyz/<repo>.git" "HEAD:refs/heads/$BRANCH"
```

Then create a PR via GitHub API (use `jq` to construct JSON safely):
```bash
PR_TITLE="chore(<skill-name>): update skill from user feedback"
PR_BODY="## Skill Update

**Skill:** <skill-name>
**Feedback category:** <category>
**Changes:** <what was added/updated in skill files>

---
Updated by Milo via user feedback"

PR_PAYLOAD=$(jq -n \
  --arg title "$PR_TITLE" \
  --arg head "$BRANCH" \
  --arg body "$PR_BODY" \
  '{title: $title, head: $head, base: "main", body: $body, draft: true}')

curl -s -X POST \
  -H "Authorization: token $GITHUB_TOKEN" \
  -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/Artemis-xyz/<repo>/pulls" \
  -d "$PR_PAYLOAD"
```

### Step 6: Write Learning Summary

Write to `/artifacts/output/feedback_summary.md`:

```markdown
## Learning Applied

**Skill:** <skill-name>
**Feedback:** <summary of user's feedback>
**Category:** <wrong_output|correct_output|new_pattern|anti_pattern>

### Skill Files Updated
<list each file and what was changed>

### Output Correction
<what was changed in the original work, or "N/A — no code correction needed">

### PR
<URL of updated or new PR, or "N/A — skill-only update committed to existing branch">
```
