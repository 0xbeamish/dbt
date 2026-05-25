{#
    Pred filter for address_balances — references bridge table.

    Purpose-built for the address_balances pipeline. References the
    _ab_backfill_targets bridge table for all backfill scopes.

    IMPORTANT: This filter is applied to the ADDRESS_BALANCES target table,
    where `address` is a single column (post-unpivot). This differs from
    the CTE filter which operates on token_transfers (from_address/to_address).

    Works with BOTH strategies:
      - delete+insert: predicate goes in WHERE clause of DELETE
      - merge: predicate goes in ON clause of MERGE
    dbt places it automatically based on incremental_strategy.
    The alias dbt_internal_dest works in both contexts (Snowflake is case-insensitive).

    Uses return() to avoid recursion in config blocks.

    Paired with build_ab_cte_filter (source-side CTE predicate).
    Both reference the same bridge table — single source of truth.

    Usage:
        {{ config(
            incremental_predicates=[
                build_ab_pred_filter(
                    lookback_days, only_run_chains,
                    backfill_targets_table='_ab_backfill_targets'
                )
            ]
        ) }}
#}

{% macro build_ab_pred_filter(lookback_days, only_run_chains=[], backfill_targets_table=none) %}
    {#- Defensive shape enforcement: fail loud if caller passed a bare string or mapping. -#}
    {%- set only_run_chains = require_string_list(only_run_chains, 'only_run_chains') -%}

    {%- if lookback_days is none -%}
        {%- if only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("dbt_internal_dest.chain IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("1=1") -%}
        {%- endif -%}
    {%- else -%}
        {%- set prefix = "dbt_internal_dest." -%}

        {%- set clauses = [] -%}

        {#- +1 buffer: target-side filter opens one day wider than source-side,
            ensuring the boundary day is fully replaced even with timezone skew -#}
        {%- do clauses.append(prefix ~ "block_date >= dateadd(day, -" ~ (lookback_days + 1) ~ ", sysdate()::date)") -%}

        {%- if backfill_targets_table is not none -%}
            {%- do clauses.append(prefix ~ "chain IN (SELECT backfill_value FROM " ~ backfill_targets_table ~ " WHERE backfill_type = 'chain')") -%}
            {%- do clauses.append(prefix ~ "contract_address IN (SELECT backfill_value FROM " ~ backfill_targets_table ~ " WHERE backfill_type = 'contract')") -%}
            {%- do clauses.append(prefix ~ "address IN (SELECT backfill_value FROM " ~ backfill_targets_table ~ " WHERE backfill_type = 'address')") -%}
        {%- endif -%}

        {%- set base_pred = clauses|join(" OR ") -%}

        {%- if only_run_chains|length > 0 -%}
            {%- set only_names = [] -%}
            {%- for chain in only_run_chains -%}
                {%- do only_names.append("'" ~ chain|lower ~ "'") -%}
            {%- endfor -%}
            {%- do return("(" ~ base_pred ~ ") AND " ~ prefix ~ "chain IN (" ~ (only_names|join(", ")) ~ ")") -%}
        {%- else -%}
            {%- do return("(" ~ base_pred ~ ")") -%}
        {%- endif -%}
    {%- endif -%}
{% endmacro %}
