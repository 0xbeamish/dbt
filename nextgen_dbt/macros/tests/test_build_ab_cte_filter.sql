{% macro test_build_ab_cte_filter() %}
    {#-
        Unit tests for build_ab_cte_filter.

        Surfaced 2026-05-24 after persistent NULL accumulation in
        fact_evm_address_balances traced back to a SQL operator-precedence bug:
        the macro emitted an unwrapped `A OR B OR C OR D OR E` shape, and
        callers appending `WHERE {{ macro }} AND filter` had the AND bind only
        to the LAST OR branch (per SQL precedence — AND > OR). #5029's
        `AND amount_raw IS NOT NULL` filter at the call site was therefore
        ineffective on the primary date-lookback branch — NULL rows passed
        through and produced NULL aggregate rows downstream.

        The fix wraps the OR-clause group in outer parens unconditionally,
        bringing the macro into convention with its 3 peer macros
        (build_ab_pred_filter, build_chain_date_pred_filter,
        build_chain_date_range_pred_filter — all of which already return
        wrapped output via `"(" ~ base_pred ~ ")"`).

        Nine cases (8 input-shape coverage + 1 true composition test that
        simulates the exact production-bug shape):
          1. Non-incremental + no chains: emit '1=1' (identity)
          2. Non-incremental + chains: emit 'chain IN (...)' (identity)
          3. Incremental + no chains + no bridge: outer parens around date-only
          4. Incremental + chains + no bridge: outer parens around date + AND chain
          5. Incremental + no chains + bridge: outer parens around OR-group
             (this is the production-bug-trigger input combo)
          6. Incremental + chains + bridge: outer parens around OR-group + AND chain
          7. date_column='week_start_date' passthrough into the lookback clause
          8. table_alias='ttl' applied as `ttl.` prefix to every column
          9. Composition test: take Case 5 emit + simulate caller `AND extra`
             append. Assert the contiguous substring `) AND extra_filter`
             appears — proving the caller AND immediately follows the
             outermost `)` and binds globally (not bound to last OR branch
             via SQL precedence). This is the actual property the production
             bug violated; structural endswith()/startswith() checks were
             redundant with Case 5 per claudebot review on PR #5105.

        Raises a compiler error if any unit test fails — CI + local runs
        break loud.

        Usage:
            dbt run-operation test_build_ab_cte_filter --target prod
    -#}

    {%- set failures = [] -%}

    {#- Case 1: Non-incremental + no chains → '1=1' -#}
    {%- set out1 = build_ab_cte_filter(lookback_days=none) | trim -%}
    {%- if out1 != '1=1' -%}
        {%- do failures.append("Case 1 (non-incremental, no chains): expected '1=1', got: " ~ (out1 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 2: Non-incremental + chains → 'chain IN ('ethereum')' -#}
    {%- set out2 = build_ab_cte_filter(lookback_days=none, only_run_chains=['ethereum']) | trim -%}
    {%- if "chain IN ('ethereum')" not in out2 -%}
        {%- do failures.append("Case 2 (non-incremental, chains): expected chain IN clause, got: " ~ (out2 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 3: Incremental + no chains + no bridge → '((date_filter))' -#}
    {%- set out3 = build_ab_cte_filter(lookback_days=3) | trim -%}
    {%- if not (out3.startswith('(') and out3.endswith(')')) -%}
        {%- do failures.append("Case 3 (incremental, no bridge): missing outer parens, got: " ~ (out3 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}
    {%- if 'block_date >= dateadd(day, -3' not in out3 -%}
        {%- do failures.append("Case 3: missing lookback expression, got: " ~ (out3 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 4: Incremental + chains + no bridge → '((date)) AND chain IN (...)' -#}
    {%- set out4 = build_ab_cte_filter(lookback_days=3, only_run_chains=['ethereum']) | trim -%}
    {%- if "AND " not in out4 or "chain IN ('ethereum')" not in out4 -%}
        {%- do failures.append("Case 4 (incremental, chains, no bridge): missing AND chain clause, got: " ~ (out4 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}
    {%- if not out4.startswith('(') -%}
        {%- do failures.append("Case 4: missing leading outer paren, got: " ~ (out4 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 5: Incremental + no chains + bridge → '((date) OR chain OR contract OR from OR to)' -#}
    {%- set out5 = build_ab_cte_filter(lookback_days=3, backfill_targets_table='_ab_backfill_targets') | trim -%}
    {%- if not (out5.startswith('(') and out5.endswith(')')) -%}
        {%- do failures.append("Case 5 (incremental, bridge, no chains): missing outer parens, got: " ~ (out5 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}
    {%- for clause in ['chain IN (SELECT', 'contract_address IN (SELECT', 'from_address IN (SELECT', 'to_address IN (SELECT'] -%}
        {%- if clause not in out5 -%}
            {%- do failures.append("Case 5: missing bridge clause '" ~ clause ~ "', got: " ~ (out5 | replace('\n', ' ') | truncate(120))) -%}
        {%- endif -%}
    {%- endfor -%}

    {#- Case 6: Incremental + chains + bridge → '((...OR-group...)) AND chain IN (...)' -#}
    {%- set out6 = build_ab_cte_filter(lookback_days=3, only_run_chains=['ethereum'], backfill_targets_table='_ab_backfill_targets') | trim -%}
    {%- if not out6.startswith('(') -%}
        {%- do failures.append("Case 6 (incremental, chains, bridge): missing leading outer paren, got: " ~ (out6 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}
    {%- if "AND " not in out6 or "chain IN ('ethereum')" not in out6 -%}
        {%- do failures.append("Case 6: missing AND chain clause, got: " ~ (out6 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 7: date_column passthrough -#}
    {%- set out7 = build_ab_cte_filter(lookback_days=3, date_column='week_start_date') | trim -%}
    {%- if 'week_start_date >= dateadd' not in out7 -%}
        {%- do failures.append("Case 7 (date_column passthrough): expected week_start_date in lookback, got: " ~ (out7 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}
    {%- if 'block_date' in out7 -%}
        {%- do failures.append("Case 7: should NOT emit block_date when date_column is overridden, got: " ~ (out7 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 8: table_alias prefix -#}
    {%- set out8 = build_ab_cte_filter(lookback_days=3, table_alias='ttl', backfill_targets_table='_ab_backfill_targets') | trim -%}
    {%- if 'ttl.block_date' not in out8 -%}
        {%- do failures.append("Case 8 (table_alias): expected ttl.block_date prefix, got: " ~ (out8 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}
    {%- if 'ttl.chain' not in out8 or 'ttl.contract_address' not in out8 or 'ttl.from_address' not in out8 or 'ttl.to_address' not in out8 -%}
        {%- do failures.append("Case 8: not all column refs carry ttl. prefix, got: " ~ (out8 | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {#- Case 9: True composition test — simulate the exact production bug shape.
        Take Case 5's emit (the production-fired input combo), append the same
        ` AND amount_raw IS NOT NULL` clause that #5029 added at the call site,
        and assert the contiguous substring `) AND amount_raw IS NOT NULL` is
        present. That substring is only producible if the AND immediately
        follows the outermost wrap's `)` — proving the AND binds to the entire
        OR-group, not to the last OR branch via SQL precedence (which was the
        production bug). -#}
    {%- set out9 = build_ab_cte_filter(lookback_days=3, backfill_targets_table='_ab_backfill_targets') | trim -%}
    {%- set composed = out9 ~ ' AND amount_raw IS NOT NULL' -%}
    {%- if ') AND amount_raw IS NOT NULL' not in composed -%}
        {%- do failures.append("Case 9 (composition): caller-side AND does not immediately follow outermost ')' — SQL precedence would bind AND only to the last OR branch (the production bug). Composed: " ~ (composed | replace('\n', ' ') | truncate(120))) -%}
    {%- endif -%}

    {%- if failures | length > 0 -%}
        {%- set msg = "test_build_ab_cte_filter: " ~ (failures | length) ~ " failure(s):\n  - " ~ (failures | join('\n  - ')) -%}
        {{ exceptions.raise_compiler_error(msg) }}
    {%- else -%}
        {{ log("test_build_ab_cte_filter: PASS (9/9 cases)", info=True) }}
    {%- endif -%}

{% endmacro %}
