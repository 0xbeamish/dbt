{% macro test_decoded_events_new_chain_event_detection(lookback_days=3, force_full_chains=[], force_full_events=[]) %}
    {#-
        Test to verify NEW CHAIN and NEW EVENT detection for fact_evm_decoded_events.

        This test validates that the build_chain_event_date_cte_filter macro generates
        correct SQL for automatically detecting and handling new chains/events.

        Usage:
            dbt run-operation test_decoded_events_new_chain_event_detection
            dbt run-operation test_decoded_events_new_chain_event_detection --args '{"force_full_chains": ["ethereum"]}'
    -#}

    {% if execute %}
        {# Track test results #}
        {% set results = [] %}

        {{ log("", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("DECODED EVENTS: NEW CHAIN & EVENT DETECTION TEST", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {# ================================================================ #}
        {# SECTION 1: THE PROBLEM WE'RE SOLVING #}
        {# ================================================================ #}
        {{ log("PROBLEM STATEMENT", info=true) }}
        {{ log("-" * 90, info=true) }}
        {{ log("", info=true) }}
        {{ log("When a NEW chain or NEW event type appears in upstream data:", info=true) }}
        {{ log("  - We need to load ALL historical data for that chain/event (not just lookback window)", info=true) }}
        {{ log("  - But we can't know at COMPILE TIME if something is new", info=true) }}
        {{ log("  - Detection must happen at RUNTIME via JOINs to the registry", info=true) }}
        {{ log("", info=true) }}
        {{ log("The macro generates a WHERE clause that:", info=true) }}
        {{ log("  - Uses LEFT JOINs to registry tables to detect chain/event status", info=true) }}
        {{ log("  - Applies lookback filter ONLY to existing chains+events", info=true) }}
        {{ log("  - Allows full historical load for new/forced chains+events", info=true) }}
        {{ log("", info=true) }}

        {# ================================================================ #}
        {# SECTION 2: INPUTS FOR THIS TEST RUN #}
        {# ================================================================ #}
        {{ log("TEST INPUTS", info=true) }}
        {{ log("-" * 90, info=true) }}
        {{ log("  lookback_days:      " ~ lookback_days, info=true) }}
        {{ log("  force_full_chains:  " ~ (force_full_chains|tojson if force_full_chains|length > 0 else "[]"), info=true) }}
        {{ log("  force_full_events:  " ~ (force_full_events|tojson if force_full_events|length > 0 else "[]"), info=true) }}
        {{ log("", info=true) }}

        {# ================================================================ #}
        {# SECTION 3: EXPECTED SQL STRUCTURE #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("EXPECTED SQL STRUCTURE (Runtime Mode)", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}
        {{ log("The WHERE clause should have this structure:", info=true) }}
        {{ log("", info=true) }}
        {{ log("  (", info=true) }}
        {{ log("      -- EXISTING: Chain in registry AND event in registry AND not forced", info=true) }}
        {{ log("      ec.artemis_chain_id is not null           -- chain exists in registry", info=true) }}
        {{ log("      and ees.topic_0 is not null               -- event exists in registry", info=true) }}
        {{ log("      and fc.chain is null                      -- not in forced chains list", info=true) }}
        {% if force_full_events|length > 0 %}
        {{ log("      and e.topic_0 not in (...)                -- not in forced events list", info=true) }}
        {% endif %}
        {{ log("      and e.block_date >= dateadd(day, -" ~ lookback_days ~ ", ...)  -- apply lookback filter", info=true) }}
        {{ log("  )", info=true) }}
        {{ log("  or ec.artemis_chain_id is null                -- NEW_CHAIN: full historical load", info=true) }}
        {{ log("  or (ec.artemis_chain_id is not null           -- NEW_EVENT: chain exists but", info=true) }}
        {{ log("      and ees.topic_0 is null)                  --   event doesn't -> full load", info=true) }}
        {{ log("  or fc.chain is not null                       -- FORCED_CHAIN: full historical load", info=true) }}
        {% if force_full_events|length > 0 %}
        {{ log("  or e.topic_0 in (...)                         -- FORCED_EVENT: full historical load", info=true) }}
        {% endif %}
        {{ log("", info=true) }}

        {{ log("How each scenario is handled:", info=true) }}
        {{ log("  ┌─────────────────┬────────────────────────────────────────────────────────┐", info=true) }}
        {{ log("  │ Scenario        │ What happens                                           │", info=true) }}
        {{ log("  ├─────────────────┼────────────────────────────────────────────────────────┤", info=true) }}
        {{ log("  │ EXISTING        │ ec!=null AND ees!=null AND fc=null → lookback filter   │", info=true) }}
        {{ log("  │ NEW_CHAIN       │ ec=null (LEFT JOIN miss) → no date filter (full load)  │", info=true) }}
        {{ log("  │ NEW_EVENT       │ ec!=null AND ees=null → no date filter (full load)     │", info=true) }}
        {{ log("  │ FORCED_CHAIN    │ fc!=null (matched forced list) → full load             │", info=true) }}
        {{ log("  │ FORCED_EVENT    │ topic_0 in forced list → full load                     │", info=true) }}
        {{ log("  └─────────────────┴────────────────────────────────────────────────────────┘", info=true) }}
        {{ log("", info=true) }}

        {# ================================================================ #}
        {# SECTION 3b: IMPLICIT DETECTION SCENARIOS (Key Feature!) #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("IMPLICIT DETECTION: How new chains/events are auto-detected at RUNTIME", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}
        {{ log("This is the KEY FEATURE: No manual override needed for new chains/events!", info=true) }}
        {{ log("Detection happens via LEFT JOIN misses at query execution time.", info=true) }}
        {{ log("", info=true) }}

        {{ log("─" * 90, info=true) }}
        {{ log("SCENARIO A: NEW CHAIN (e.g., 'monad' added to upstream, not yet in registry)", info=true) }}
        {{ log("─" * 90, info=true) }}
        {{ log("", info=true) }}
        {{ log("  Setup:", info=true) }}
        {{ log("    - Registry has: ethereum, arbitrum, base (existing chains)", info=true) }}
        {{ log("    - Upstream fact_evm_events now has: ethereum, arbitrum, base, MONAD (new!)", info=true) }}
        {{ log("", info=true) }}
        {{ log("  At query runtime for a 'monad' row:", info=true) }}
        {{ log("    LEFT JOIN existing_chains ec ON e.artemis_chain_id = ec.artemis_chain_id", info=true) }}
        {{ log("    → ec.artemis_chain_id = NULL (no match in registry!)", info=true) }}
        {{ log("", info=true) }}
        {{ log("  WHERE clause evaluation:", info=true) }}
        {{ log("    (ec.artemis_chain_id is not null ...)  → FALSE (ec is null)", info=true) }}
        {{ log("    OR ec.artemis_chain_id is null         → TRUE  ← This clause fires!", info=true) }}
        {{ log("", info=true) }}
        {{ log("  Result: Row PASSES filter with NO date restriction → FULL BACKFILL for monad", info=true) }}
        {{ log("", info=true) }}

        {{ log("─" * 90, info=true) }}
        {{ log("SCENARIO B: NEW EVENT (e.g., new 'Liquidation' event on existing chain)", info=true) }}
        {{ log("─" * 90, info=true) }}
        {{ log("", info=true) }}
        {{ log("  Setup:", info=true) }}
        {{ log("    - Registry has ethereum with events: Transfer, Approval, Swap", info=true) }}
        {{ log("    - Upstream now has ethereum with: Transfer, Approval, Swap, LIQUIDATION (new!)", info=true) }}
        {{ log("", info=true) }}
        {{ log("  At query runtime for a 'Liquidation' event on ethereum:", info=true) }}
        {{ log("    LEFT JOIN existing_chains ec ...        → ec.artemis_chain_id = 'eth_id' (match!)", info=true) }}
        {{ log("    LEFT JOIN existing_event_signatures ees → ees.topic_0 = NULL (no match!)", info=true) }}
        {{ log("", info=true) }}
        {{ log("  WHERE clause evaluation:", info=true) }}
        {{ log("    (ec... is not null AND ees... is not null ...)  → FALSE (ees is null)", info=true) }}
        {{ log("    OR ec.artemis_chain_id is null                  → FALSE (ec is not null)", info=true) }}
        {{ log("    OR (ec... is not null AND ees... is null)       → TRUE  ← This clause fires!", info=true) }}
        {{ log("", info=true) }}
        {{ log("  Result: Row PASSES filter with NO date restriction → FULL BACKFILL for Liquidation", info=true) }}
        {{ log("", info=true) }}

        {{ log("─" * 90, info=true) }}
        {{ log("SCENARIO C: EXISTING chain + event (normal incremental)", info=true) }}
        {{ log("─" * 90, info=true) }}
        {{ log("", info=true) }}
        {{ log("  At query runtime for a 'Transfer' event on ethereum (both in registry):", info=true) }}
        {{ log("    LEFT JOIN existing_chains ec ...        → ec.artemis_chain_id = 'eth_id' (match!)", info=true) }}
        {{ log("    LEFT JOIN existing_event_signatures ees → ees.topic_0 = '0xddf...' (match!)", info=true) }}
        {{ log("    LEFT JOIN forced_chains fc ...          → fc.chain = NULL (not forced)", info=true) }}
        {{ log("", info=true) }}
        {{ log("  WHERE clause evaluation:", info=true) }}
        {{ log("    (ec... is not null AND ees... is not null AND fc... is null", info=true) }}
        {{ log("     AND block_date >= dateadd(-" ~ lookback_days ~ " days))     → Only if within lookback!", info=true) }}
        {{ log("", info=true) }}
        {{ log("  Result: Row only passes if block_date >= lookback → INCREMENTAL load", info=true) }}
        {{ log("", info=true) }}

        {# ================================================================ #}
        {# SECTION 4: ACTUAL GENERATED SQL #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("ACTUAL GENERATED SQL", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {# Generate the actual SQL #}
        {% set runtime_sql = build_chain_event_date_cte_filter(
            lookback_days,
            force_full_chains,
            force_full_events,
            table_alias='e',
            existing_chain_col='ec.artemis_chain_id',
            existing_event_col='ees.topic_0',
            forced_chain_col='fc.chain'
        ) | trim %}

        {{ log("Macro call:", info=true) }}
        {{ log("  build_chain_event_date_cte_filter(", info=true) }}
        {{ log("      lookback_days=" ~ lookback_days ~ ",", info=true) }}
        {{ log("      force_full_chains=" ~ (force_full_chains|tojson if force_full_chains|length > 0 else "[]") ~ ",", info=true) }}
        {{ log("      force_full_events=" ~ ("[" ~ force_full_events|length ~ " items]" if force_full_events|length > 0 else "[]") ~ ",", info=true) }}
        {{ log("      table_alias='e',", info=true) }}
        {{ log("      existing_chain_col='ec.artemis_chain_id',", info=true) }}
        {{ log("      existing_event_col='ees.topic_0',", info=true) }}
        {{ log("      forced_chain_col='fc.chain'", info=true) }}
        {{ log("  )", info=true) }}
        {{ log("", info=true) }}

        {{ log("Generated SQL:", info=true) }}
        {{ log("-" * 90, info=true) }}
        {% for line in runtime_sql.split('\n') %}
        {{ log("  " ~ line, info=true) }}
        {% endfor %}
        {{ log("-" * 90, info=true) }}
        {{ log("", info=true) }}

        {# ================================================================ #}
        {# SECTION 5: VERIFICATION - Check each clause exists #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("VERIFICATION: Checking required clauses exist", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {# Define expected patterns and check each #}
        {% set checks = [] %}

        {# Check 1: EXISTING - chain in registry #}
        {% set has_existing_chain = "ec.artemis_chain_id is not null" in runtime_sql %}
        {% do checks.append({"name": "EXISTING: chain in registry check", "pattern": "ec.artemis_chain_id is not null", "found": has_existing_chain}) %}

        {# Check 2: EXISTING - event in registry #}
        {% set has_existing_event = "ees.topic_0 is not null" in runtime_sql %}
        {% do checks.append({"name": "EXISTING: event in registry check", "pattern": "ees.topic_0 is not null", "found": has_existing_event}) %}

        {# Check 3: EXISTING - not forced chain #}
        {% set has_not_forced = "fc.chain is null" in runtime_sql %}
        {% do checks.append({"name": "EXISTING: not forced chain check", "pattern": "fc.chain is null", "found": has_not_forced}) %}

        {# Check 4: EXISTING - lookback filter #}
        {% set expected_date = "e.block_date >= dateadd(day, -" ~ lookback_days %}
        {% set has_date_filter = expected_date in runtime_sql %}
        {% do checks.append({"name": "EXISTING: lookback filter (-" ~ lookback_days ~ " days)", "pattern": expected_date ~ "...", "found": has_date_filter}) %}

        {# Check 5: NEW_CHAIN clause #}
        {% set has_new_chain = "ec.artemis_chain_id is null" in runtime_sql %}
        {% do checks.append({"name": "NEW_CHAIN: full load trigger", "pattern": "or ec.artemis_chain_id is null", "found": has_new_chain}) %}

        {# Check 6: NEW_EVENT clause #}
        {% set has_new_event = "(ec.artemis_chain_id is not null and ees.topic_0 is null)" in runtime_sql %}
        {% do checks.append({"name": "NEW_EVENT: full load trigger", "pattern": "(ec... is not null and ees... is null)", "found": has_new_event}) %}

        {# Check 7: FORCED_CHAIN clause #}
        {% set has_forced_chain = "fc.chain is not null" in runtime_sql %}
        {% do checks.append({"name": "FORCED_CHAIN: full load trigger", "pattern": "or fc.chain is not null", "found": has_forced_chain}) %}

        {# Check 8: FORCED_EVENT clause (only if events specified) #}
        {% if force_full_events|length > 0 %}
            {% set has_forced_event_exclude = "topic_0 not in" in runtime_sql %}
            {% set has_forced_event_include = "topic_0 in" in runtime_sql and "not in" not in runtime_sql.split("topic_0 in")[0][-10:] %}
            {% do checks.append({"name": "FORCED_EVENT: exclude from EXISTING", "pattern": "topic_0 not in (...)", "found": has_forced_event_exclude}) %}
            {% do checks.append({"name": "FORCED_EVENT: include for full load", "pattern": "or ... topic_0 in (...)", "found": has_forced_event_include}) %}
        {% endif %}

        {# Display all checks #}
        {% set all_passed = true %}
        {% for check in checks %}
            {% if check.found %}
                {{ log("  ✅ " ~ check.name, info=true) }}
                {{ log("     Pattern: " ~ check.pattern, info=true) }}
            {% else %}
                {{ log("  ❌ " ~ check.name, info=true) }}
                {{ log("     Expected pattern: " ~ check.pattern, info=true) }}
                {% set all_passed = false %}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}

        {% do results.append({"test": "runtime_mode_clauses", "passed": all_passed}) %}

        {# ================================================================ #}
        {# SECTION 6: COMPARE MODE 1 (Simple) vs MODE 2 (Runtime) #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("MODE COMPARISON: Simple vs Runtime", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {% set simple_sql = build_chain_event_date_cte_filter(
            lookback_days,
            force_full_chains,
            force_full_events
        ) | trim %}

        {{ log("MODE 1 - Simple (used by downstream_hashes CTE):", info=true) }}
        {{ log("  When: JOIN columns NOT provided to macro", info=true) }}
        {{ log("  Behavior: Standard date filter, can't detect new chains/events", info=true) }}
        {{ log("  SQL: " ~ simple_sql, info=true) }}
        {{ log("", info=true) }}

        {{ log("MODE 2 - Runtime (used by events CTE):", info=true) }}
        {{ log("  When: JOIN columns ARE provided to macro", info=true) }}
        {{ log("  Behavior: Adapts at runtime based on registry JOINs", info=true) }}
        {{ log("  SQL: [shown above - " ~ runtime_sql.split('\n')|length ~ " lines]", info=true) }}
        {{ log("", info=true) }}

        {# Verify modes are different #}
        {% set modes_different = simple_sql != runtime_sql %}
        {% set mode1_is_simple = "block_date >= dateadd" in simple_sql and "ec.artemis_chain_id" not in simple_sql %}
        {% set mode2_is_runtime = "ec.artemis_chain_id is not null" in runtime_sql and "ec.artemis_chain_id is null" in runtime_sql %}

        {{ log("Verification:", info=true) }}
        {{ log("  Mode 1 is simple (no runtime columns): " ~ ("✅" if mode1_is_simple else "❌"), info=true) }}
        {{ log("  Mode 2 is runtime (has detection logic): " ~ ("✅" if mode2_is_runtime else "❌"), info=true) }}
        {{ log("  Modes produce different SQL: " ~ ("✅" if modes_different else "❌"), info=true) }}
        {{ log("", info=true) }}

        {% do results.append({"test": "mode_differentiation", "passed": mode1_is_simple and mode2_is_runtime and modes_different}) %}

        {# ================================================================ #}
        {# SECTION 7: FULL REFRESH BEHAVIOR #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("FULL REFRESH BEHAVIOR (lookback_days=none)", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {% set full_refresh_sql = build_chain_event_date_cte_filter(
            none,
            force_full_chains,
            force_full_events,
            table_alias='e',
            existing_chain_col='ec.artemis_chain_id',
            existing_event_col='ees.topic_0',
            forced_chain_col='fc.chain'
        ) | trim %}

        {{ log("When --full-refresh is used, lookback_days becomes none.", info=true) }}
        {{ log("Expected: Return '1=1' to load ALL data (no filtering)", info=true) }}
        {{ log("", info=true) }}
        {{ log("Actual SQL: " ~ full_refresh_sql, info=true) }}
        {{ log("", info=true) }}

        {% set full_refresh_correct = full_refresh_sql == "1=1" %}
        {{ log("Verification: " ~ ("✅ Correctly returns 1=1" if full_refresh_correct else "❌ Should return 1=1"), info=true) }}
        {{ log("", info=true) }}

        {% do results.append({"test": "full_refresh_behavior", "passed": full_refresh_correct}) %}

        {# ================================================================ #}
        {# SECTION 8: PREDICATE FILTER COMPARISON #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("PREDICATE FILTER (for MERGE target table)", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {% set pred_sql = build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events) %}

        {{ log("The PREDICATE filter is used in incremental_predicates config to filter", info=true) }}
        {{ log("the TARGET table during MERGE. It does NOT need runtime mode because:", info=true) }}
        {{ log("  - NEW chains have NO rows in target (all INSERTs, pred irrelevant)", info=true) }}
        {{ log("  - NEW events have NO rows in target (all INSERTs, pred irrelevant)", info=true) }}
        {{ log("  - Only EXISTING data needs predicate filtering", info=true) }}
        {{ log("", info=true) }}

        {{ log("Predicate SQL: " ~ pred_sql, info=true) }}
        {{ log("", info=true) }}

        {{ log("Safety Buffer Verification:", info=true) }}
        {{ log("  CTE filter uses:  -" ~ lookback_days ~ " days (exact)", info=true) }}
        {{ log("  PRED filter uses: -" ~ (lookback_days + 1) ~ " days (+1 buffer)", info=true) }}
        {{ log("  Why: Target window 1 day wider ensures edge records can match", info=true) }}
        {{ log("", info=true) }}

        {% set pred_has_buffer = "-" ~ (lookback_days + 1) in pred_sql %}
        {% set cte_has_exact = "-" ~ lookback_days in simple_sql and "-" ~ (lookback_days + 1) not in simple_sql %}

        {{ log("  CTE has exact lookback (-" ~ lookback_days ~ "): " ~ ("✅" if cte_has_exact else "❌"), info=true) }}
        {{ log("  PRED has +1 buffer (-" ~ (lookback_days + 1) ~ "): " ~ ("✅" if pred_has_buffer else "❌"), info=true) }}
        {{ log("", info=true) }}

        {% do results.append({"test": "safety_buffer", "passed": pred_has_buffer and cte_has_exact}) %}

        {# ================================================================ #}
        {# SECTION 9: INPUT PERMUTATIONS - Show SQL for different scenarios #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("INPUT PERMUTATIONS: How SQL changes with different inputs", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {# Define test permutations #}
        {% set permutations = [
            {"name": "Default (no overrides)", "lookback": 3, "chains": [], "events": []},
            {"name": "With force_full_chains=['ethereum']", "lookback": 3, "chains": ["ethereum"], "events": []},
            {"name": "With force_full_events (Transfer)", "lookback": 3, "chains": [], "events": ["0xddf252ad..."]},
            {"name": "With BOTH forced chains and events", "lookback": 3, "chains": ["ethereum"], "events": ["0xddf252ad..."]},
            {"name": "Full refresh (lookback=none)", "lookback": none, "chains": [], "events": []}
        ] %}

        {% for perm in permutations %}
            {{ log("─" * 90, info=true) }}
            {{ log("PERMUTATION: " ~ perm.name, info=true) }}
            {{ log("─" * 90, info=true) }}
            {{ log("  Inputs: lookback=" ~ perm.lookback ~ ", chains=" ~ perm.chains ~ ", events=" ~ (perm.events|length ~ " items" if perm.events|length > 0 else "[]"), info=true) }}
            {{ log("", info=true) }}

            {# Generate SQL for this permutation #}
            {% set perm_sql = build_chain_event_date_cte_filter(
                perm.lookback,
                perm.chains,
                perm.events,
                table_alias='e',
                existing_chain_col='ec.artemis_chain_id',
                existing_event_col='ees.topic_0',
                forced_chain_col='fc.chain'
            ) | trim %}

            {{ log("  Generated SQL:", info=true) }}
            {% for line in perm_sql.split('\n') %}
            {{ log("    " ~ line, info=true) }}
            {% endfor %}
            {{ log("", info=true) }}

            {# Highlight key differences from default #}
            {% if perm.chains|length > 0 and perm.events|length == 0 and perm.lookback is not none %}
            {{ log("  📌 Note: SQL looks same as default - forced chains handled via fc.chain JOIN", info=true) }}
            {{ log("           The 'or fc.chain is not null' clause catches rows matching forced_chains CTE", info=true) }}
            {% endif %}
            {% if perm.events|length > 0 and perm.lookback is not none %}
            {{ log("  📌 Note: EXISTING clause now has 'and e.topic_0 not in (...)' to exclude forced events", info=true) }}
            {{ log("  📌 Note: Added 'or e.topic_0 in (...)' clause for forced event full load", info=true) }}
            {% endif %}
            {% if perm.chains|length > 0 and perm.events|length > 0 and perm.lookback is not none %}
            {{ log("  📌 Note: Forced chains still handled via JOIN (fc.chain is not null)", info=true) }}
            {% endif %}
            {% if perm.lookback is none %}
            {{ log("  📌 Note: Returns simple '1=1' - all runtime logic bypassed for full refresh", info=true) }}
            {% endif %}
            {{ log("", info=true) }}
        {% endfor %}

        {# ================================================================ #}
        {# SECTION 10: SUMMARY #}
        {# ================================================================ #}
        {{ log("=" * 90, info=true) }}
        {{ log("TEST SUMMARY", info=true) }}
        {{ log("=" * 90, info=true) }}
        {{ log("", info=true) }}

        {% set passed_count = results | selectattr("passed", "equalto", true) | list | length %}
        {% set total_count = results | length %}

        {% for result in results %}
            {% if result.passed %}
                {{ log("  ✅ " ~ result.test, info=true) }}
            {% else %}
                {{ log("  ❌ " ~ result.test, info=true) }}
            {% endif %}
        {% endfor %}
        {{ log("", info=true) }}

        {% if passed_count == total_count %}
            {{ log("🎉 ALL TESTS PASSED (" ~ passed_count ~ "/" ~ total_count ~ ")", info=true) }}
        {% else %}
            {{ log("⚠️  SOME TESTS FAILED (" ~ passed_count ~ "/" ~ total_count ~ " passed)", info=true) }}
        {% endif %}
        {{ log("", info=true) }}

        {{ log("=" * 90, info=true) }}

    {% endif %}

    {{ return("") }}
{% endmacro %}
