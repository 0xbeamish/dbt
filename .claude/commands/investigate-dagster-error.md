# Investigate Dagster/dbt Error

Systematically investigate and diagnose Dagster pipeline errors affecting dbt models, then create a PR with the fix.

## Required Context

**Repositories needed:**
- Current directory (dbt repo) - dbt models, macros, and SQL definitions
- `../gokustats-back-end` - Dagster jobs, schedules, and sensors

**User must provide:**
- The Dagster error log (paste or file path)

---

## Investigation Workflow

### Phase 1: Parse Error and Identify Affected Models

1. **Extract key information from the error log:**
   - Model name(s) that failed
   - Error type (compilation error, runtime error, etc.)
   - Specific error message
   - Line numbers if available

2. **Locate the affected model files:**
   ```
   Search in ./models/ for the model name
   Read the model SQL to understand its structure
   ```

3. **Identify if a macro is involved:**
   - Check if the model uses `{{ macro_name() }}` calls
   - Read the macro definition in `./macros/`

---

### Phase 2: Dependency Analysis

1. **Trace UPSTREAM dependencies:**
   - Find all `{{ ref('model_name') }}` calls in the affected model
   - Find all `{{ source('source_name', 'table_name') }}` calls
   - Recursively trace upstream models

2. **Trace DOWNSTREAM dependencies:**
   - Search for models that `{{ ref() }}` the affected model
   - Check Dagster jobs that include the affected model

3. **Create a dependency diagram:**
   ```
   upstream_table_1 ──┐
                      ├──▶ affected_model ──▶ downstream_model_1
   upstream_table_2 ──┘                   └──▶ downstream_model_2
   ```

4. **Check Dagster job configuration:**
   ```
   Search ../gokustats-back-end/artemis_dagster/jobs/ for the model name
   Identify which job/schedule includes this model
   Check if schedule is enabled (default_status)
   ```

---

### Phase 3: Generate Diagnostic SQL Queries

Create SQL queries using **full FQN format: `DATABASE.SCHEMA.TABLE`**

1. **Table metadata query:**
   ```sql
   SELECT table_name, created, last_altered, row_count
   FROM <DATABASE>.INFORMATION_SCHEMA.TABLES
   WHERE table_schema = '<SCHEMA>'
     AND table_name IN ('<AFFECTED_TABLES>');
   ```

2. **Column type query (for type mismatch errors):**
   ```sql
   SELECT table_name, column_name, data_type
   FROM <DATABASE>.INFORMATION_SCHEMA.COLUMNS
   WHERE table_schema = '<SCHEMA>'
     AND table_name LIKE '<PATTERN>'
     AND column_name IN ('<RELEVANT_COLUMNS>')
   ORDER BY table_name;
   ```

3. **Reproducible error query (if applicable):**
   ```sql
   -- Query that reproduces the error condition
   SELECT ... FROM <DATABASE>.<SCHEMA>.<TABLE1>
   UNION ALL
   SELECT ... FROM <DATABASE>.<SCHEMA>.<TABLE2>;
   ```

**Default database/schema:** `PC_DBT_DB.PROD` unless otherwise specified.

---

### Phase 4: Git History Investigation

1. **Check recent changes to affected model:**
   ```bash
   git log --oneline -10 -- <path_to_model>
   ```

2. **Check recent changes to related macro:**
   ```bash
   git log --oneline -10 -- <path_to_macro>
   ```

3. **Find when a specific pattern was introduced:**
   ```bash
   git log --oneline -p -S "<search_term>" -- <path>
   ```

4. **Check Dagster job history:**
   ```bash
   cd ../gokustats-back-end
   git log --oneline -10 -- artemis_dagster/jobs/
   git log --oneline -p -S "<model_name>" -- "*.py"
   ```

5. **For each relevant commit, extract:**
   - Commit hash
   - Author
   - Date
   - PR number (from commit message)
   - What changed

---

### Phase 5: Create Timeline

Build a timeline table showing the sequence of events:

```markdown
| Date | Repository | Commit | PR | Author | Event | Impact |
|------|------------|--------|-----|--------|-------|--------|
| YYYY-MM-DD | repo-name | `abc1234` | #123 | @author | Description | Impact |
```

**Key events to capture:**
- When affected models were last successfully built
- When the bug-introducing change was made
- When any trigger events occurred (schedule changes, dependency updates)
- When the error manifested

---

### Phase 6: Root Cause Summary

Provide a structured summary:

1. **What failed:** Model name and error type
2. **Why it failed:** Technical root cause
3. **When the bug was introduced:** Date, commit, PR
4. **Why it manifested now:** What triggered the build
5. **The fix:** What code change resolves the issue

---

### Phase 7: Apply Fix and Create PR

**IMPORTANT: After identifying the fix, automatically create a PR.**

1. **Apply the code fix:**
   - Use the Edit tool to make the necessary changes
   - Ensure changes follow existing code patterns

2. **Create a bugfix branch:**
   ```bash
   git checkout -b bugfix/<short-description-of-fix>
   ```

   Branch naming convention:
   - `bugfix/fix-<model-name>-<error-type>` for model fixes
   - `bugfix/fix-<macro-name>-<issue>` for macro fixes
   - `bugfix/fix-<test-name>-column-ref` for test configuration fixes

3. **Stage and commit the changes:**
   ```bash
   git add <modified-files>
   git commit -m "<descriptive commit message>"
   ```

   Commit message should be concise but descriptive, e.g.:
   - "Fix invalid column reference in stablecoin test"
   - "Correct type mismatch in transfers model"

4. **Push the branch:**
   ```bash
   git push -u origin bugfix/<branch-name>
   ```

5. **Create the Pull Request using gh CLI:**
   ```bash
   gh pr create --title "<PR title>" --body "$(cat <<'EOF'
   ## Summary
   <1-2 sentence description of what was fixed>

   ## Root Cause
   <Brief explanation of why the error occurred, including the PR that introduced it if known>

   ## The Fix
   <Description of the code change with before/after if helpful>

   ## Files Changed
   - `<path/to/file1>`
   - `<path/to/file2>`

   ## Testing
   <How to validate the fix, e.g., dbt commands to run>

   ## Timeline
   | Date | Event |
   |------|-------|
   | <date> | Bug introduced in PR #XXX |
   | <date> | Error manifested in production |
   | <date> | Fix applied |

   ---
   🤖 Generated with Claude Code
   EOF
   )"
   ```

6. **Return the PR URL to the user**

---

### Phase 8: Post-PR Recommendations

1. **Post-merge dbt commands:**
   ```bash
   # Rebuild affected models
   dbt run -s <model_name> --full-refresh

   # Rebuild with upstream dependencies
   dbt run -s +<model_name> --full-refresh

   # Rebuild with downstream dependencies
   dbt run -s <model_name>+ --full-refresh

   # Full lineage rebuild
   dbt run -s +<model_name>+ --full-refresh
   ```

2. **Validation queries:** SQL to verify the fix worked

---

## Output Format

The investigation will produce:

1. **Investigation Report** (displayed in terminal):
   - Executive Summary (2-3 sentences)
   - Timeline Table (key events)
   - Dependency Diagram (ASCII art)
   - Root Cause Analysis (with code snippets)
   - Supporting Evidence (SQL queries)

2. **Pull Request** (created on GitHub):
   - Clear title describing the fix
   - Structured body with root cause, fix details, and testing instructions
   - All relevant files committed

3. **Post-Merge Instructions** (displayed in terminal):
   - dbt commands to run after merging
   - Validation queries

---

## Example Invocation

```
/investigate-dagster-error

<paste error log here>
```

The agent will then:
1. Parse the error
2. Locate affected models
3. Trace dependencies
4. Search git history
5. Generate diagnostic queries
6. Build timeline
7. **Apply the fix**
8. **Create a branch, commit, and push**
9. **Open a PR with full documentation**
10. Provide post-merge instructions
