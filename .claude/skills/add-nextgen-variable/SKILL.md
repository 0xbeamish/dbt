---
name: add-nextgen-variable
description: Use when adding a new dbt variable to the nextgen project — guides through model implementation, central logging, dbt_project.yml defaults, and Dagster config in gokustats-back-end
---

# Add NextGen Variable

Guided workflow for adding a dbt variable to the nextgen EVM pipeline. Covers all touchpoints: model usage, central logging, project defaults, and Dagster orchestration config.

## Step 1: Gather Requirements

Ask the user:
1. **Variable name** — what should it be called? (e.g., `fully_backfill_contracts`)
2. **Type and default** — string, bool, int, list? What's the default? (e.g., `[]`)
3. **Which models use it** — where will `var('name', default)` be called?
4. **Purpose** — one-line description for logging and documentation

## Step 2: Add to Models

At the top of each consuming model, add the `var()` declaration following the existing pattern:

```jinja
{% set my_variable = var('my_variable', default_value) %}
```

**Pattern reference** — see the top of:
- `nextgen_dbt/models/core/evm/fact_evm_decoded_events.sql`
- `nextgen_dbt/models/core/evm/fact_evm_token_transfers.sql`

Then use the variable in the model's SQL/Jinja logic as needed.

## Step 3: Add to Central Logging

**File:** `nextgen_dbt/macros/helpers/log_run_configuration.sql`

This macro is called via `on-run-start` and prints all config at the beginning of every dbt run.

**a)** Add a `var()` read near the top with the other variable reads:

```jinja
{%- set my_variable = var('my_variable', default_value) -%}
```

**b)** Add a log line in the appropriate section. Match the existing alignment:

For simple scalar variables, add near the other scalar lines:
```jinja
{{ log("  my_variable:    " ~ (my_variable if my_variable is not none else "not set"), info=true) }}
```

For list variables, add near `fully_backfill_chains`/`fully_backfill_events`:
```jinja
{{ log("  my_variable:       " ~ (my_variable|join(", ") if my_variable|length > 0 else "not set"), info=true) }}
```

For boolean protection variables, add to the `FULL REFRESH PROTECTION STATUS` block:
```jinja
{{ log("    allow_full_refresh_xxx:    " ~ allow_fr_xxx ~ (" (UNLOCKED)" if allow_fr_xxx else " (protected)"), info=true) }}
```

**c)** Update the docstring at the top of the macro to list the new variable.

## Step 4: Add to dbt_project.yml (if needed)

**File:** `nextgen_dbt/dbt_project.yml` — `vars:` section (near bottom of file).

Only add here if the variable needs a project-level default. Many variables use inline defaults via `var('name', default)` in models/macros and skip this file.

Add if: the variable is commonly used across many models and benefits from a single project-level default.

## Step 5: Add to Dagster Config

The Dagster orchestrator needs to know about the variable so it can be set via the Dagster UI for production runs.

**Locate the gokustats-back-end repo.** It's typically a sibling directory to the dbt repo. Find it relative to the dbt project:

```
../gokustats-back-end/        (or wherever the user has it cloned)
```

### 5a. Add to NextgenDbtConfig class

**File:** `artemis_dagster/resources/__init__.py`

Find the `NextgenDbtConfig(Config)` class and add the new field following the pattern:

```python
class NextgenDbtConfig(Config):
    # ... existing fields ...
    my_variable: Optional[type] = default_value
```

Type mapping:
| dbt type | Python type | Default |
|----------|-------------|---------|
| `[]` (list) | `Optional[list[str]]` | `[]` |
| `false` (bool) | `Optional[bool]` | `False` |
| `none` (int) | `Optional[int]` | `None` |
| `'value'` (string) | `Optional[str]` | `None` |

### 5b. Add to vars_dict builder

**File:** `artemis_dagster/dbt_assets/snowflake_nextgen.py`

Find the `vars_dict = {}` block in the asset function and add conditional passthrough following the existing pattern:

For booleans:
```python
if config.my_variable:
    vars_dict["my_variable"] = True
```

For lists:
```python
if config.my_variable:
    vars_dict["my_variable"] = config.my_variable
```

For optional scalars:
```python
if config.my_variable:
    vars_dict["my_variable"] = str(config.my_variable)
```

**Note:** Some existing config fields are defined in `NextgenDbtConfig` but NOT yet passed through `vars_dict`. Check both files to see if the variable is already defined but just missing the passthrough.

## Step 6: Verify

1. **Compile check:** `dbt compile -s <model>` — verify the variable is recognized
2. **Logging check:** `dbt run -s <any_model>` — verify the variable appears in the run configuration output
3. **Default check:** Run without setting the variable — verify default behavior is correct
4. **Override check:** Run with `--vars '{"my_variable": value}'` — verify the override works

## Step 7: Companion PR for gokustats-back-end

Changes to the Dagster config live in a **separate repo** and need their own branch + PR. Create a branch in gokustats-back-end, commit only the Dagster changes, and reference the dbt PR in the description:

```bash
cd <gokustats-back-end-dir>
git checkout main && git pull
git checkout -b feat/<descriptive-name>
git add artemis_dagster/resources/__init__.py artemis_dagster/dbt_assets/snowflake_nextgen.py
git commit -m "feat(dagster): <description>"
git push -u origin feat/<descriptive-name>
gh pr create --title "..." --body "Companion to Artemis-xyz/dbt#NNNN"
```

Both PRs should reference each other and be merged together.

## File Checklist

| File | Action |
|------|--------|
| `nextgen_dbt/models/core/evm/<model>.sql` | Add `var()` declaration and usage |
| `nextgen_dbt/macros/helpers/log_run_configuration.sql` | Add var read + log line + update docstring |
| `nextgen_dbt/dbt_project.yml` | Add to `vars:` section (if needed) |
| `gokustats-back-end/.../resources/__init__.py` | Add field to `NextgenDbtConfig` |
| `gokustats-back-end/.../dbt_assets/snowflake_nextgen.py` | Add to `vars_dict` builder |
