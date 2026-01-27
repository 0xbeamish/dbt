# Investigate Dagster/dbt Error

Systematically investigate and diagnose Dagster pipeline errors affecting dbt models.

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

### Phase 7: Remediation Recommendations

1. **Code fix:** Describe the required code change

2. **Post-merge dbt commands:**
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

3. **Validation queries:** SQL to verify the fix worked

---

## Output Format

Generate a PR description or investigation report with:

1. **Executive Summary** (2-3 sentences)
2. **Timeline Table** (key events)
3. **Dependency Diagram** (ASCII art)
4. **Root Cause Analysis** (with code snippets)
5. **Supporting Evidence** (SQL queries and results)
6. **Fix Applied** (code diff)
7. **Post-Merge Steps** (dbt commands)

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
7. Recommend fixes
