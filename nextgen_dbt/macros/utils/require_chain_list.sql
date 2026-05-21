{% macro require_chain_list(raw, var_name) %}
{#-
    Strict shape enforcement for list-typed chain-scope vars (only_run_chains,
    fully_backfill_chains). Fail-loud on operator misuse rather than silent
    string-coercion or character-iteration.

    Why fail-loud: operator typed `--vars '{"only_run_chains": "ethereum"}'`
    (bare string) when the contract is `--vars '{"only_run_chains": ["ethereum"]}'`.
    Bare string passed to `for c in x` in Jinja iterates over characters, so
    `LOWER(chain) IN ('e','t','h','e','r','e','u','m')` — zero matches, silent
    no-op. A compile-time error with a corrective hint catches the mistake at
    `dbt compile` instead of producing a successful-looking zero-row run.

    Branches in strict order — `is mapping` and `is string` BOTH precede
    `is sequence` because mappings and strings are sequences in Jinja2:

      none                  → []  (var unset)
      ''  (empty string)    → []  (var explicitly cleared)
      mapping (dict)        → compiler error
      string (non-empty)    → compiler error with corrective --vars hint
      sequence (list/tuple) → list(raw)
      anything else         → compiler error

    Args:
      raw: the raw var value from `var('<var_name>', [])`
      var_name: str — the var name (must match the actual --vars key, e.g.
                      'only_run_chains', so the hint quotes the right token).

    Returns:
      list[str] on the happy path; raises compiler_error otherwise.

    Usage at every var-read site:
      {% set only_run_chains = require_chain_list(var('only_run_chains', []), 'only_run_chains') %}

    Note: this macro returns a NEW list (via `raw | list`). Do NOT call it
    inside macros that rely on in-place mutation of the caller's list (see
    apply_metrics_chain_presence_detection for the load-bearing example).
    Normalize at the caller's var-read site instead.
-#}
{%- if raw is none -%}
    {%- do return([]) -%}
{%- elif raw is mapping -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " must be a list of chain names (strings), got mapping/object: " ~ (raw | string)
        ~ ". Pass as `--vars '{\"" ~ var_name ~ "\": [\"ethereum\"]}'`."
    ) -%}
{%- elif raw is string -%}
    {%- if raw == '' -%}
        {%- do return([]) -%}
    {%- else -%}
        {%- do exceptions.raise_compiler_error(
            var_name ~ " must be a list of chain names (strings), got bare string '" ~ raw ~ "'. "
            ~ "Pass as `--vars '{\"" ~ var_name ~ "\": [\"" ~ raw ~ "\"]}'`, "
            ~ "not `--vars '{\"" ~ var_name ~ "\": \"" ~ raw ~ "\"}'`. "
            ~ "Note: chain names are canonical slugs from chains_seed.csv "
            ~ "(e.g. 'ethereum', not 'eth')."
        ) -%}
    {%- endif -%}
{%- elif raw is sequence -%}
    {%- do return(raw | list) -%}
{%- else -%}
    {%- do exceptions.raise_compiler_error(
        var_name ~ " must be a list of chain names (strings), got " ~ (raw | string) ~ ". "
        ~ "Pass as `--vars '{\"" ~ var_name ~ "\": [\"ethereum\"]}'`."
    ) -%}
{%- endif -%}
{% endmacro %}
