{% macro reset_metadata_recency(dimension_name, consumer_model, chains=[], target_value='1970-01-01') %}
{#-
    Canonical reset macro for CORE.REGISTRY.METADATA_RECENCY watermarks.

    Sets BOTH `synced_through_ts` and `last_synced_at` to `target_value` for the
    matching (dimension_name, consumer_model[, chain]) rows. Default
    `target_value='1970-01-01'` writes the epoch sentinel — the schema invariant
    described in `models/registries/int_metadata_recency.sql` header:

        last_synced_at IS NEVER NULL.
          - insert default = '1970-01-01'::TIMESTAMP_NTZ ("never synced" sentinel)
          - post-hook advance = CURRENT_TIMESTAMP() (via update_metadata_recency)
          - manual reset = '1970-01-01'::TIMESTAMP_NTZ (this macro)

    The companion post-hook (`update_metadata_recency`) keys its
    "always advance new/epoch chains" branch on `synced_through_ts =
    '1970-01-01'::TIMESTAMP_NTZ`. Setting `last_synced_at` to NULL (instead of
    the sentinel) violates the invariant AND breaks that detection — the next
    post-hook run skips the chain because the synced_through_ts isn't at the
    sentinel value. This macro keeps the two columns coherent on every reset.

    Args:
        dimension_name:  Dimension discriminator (e.g., 'events_metadata',
                         'stablecoin_contracts'). Matches the value in the
                         metadata_recency row.
        consumer_model:  Downstream model identifier (e.g., 'decoded_events',
                         'token_transfer_metrics').
        chains:          Optional list of chain names. When non-empty, restricts
                         the reset to the named chains. When empty, resets every
                         row matching (dimension_name, consumer_model) — use with
                         care; intended for whole-consumer rewinds.
        target_value:    Timestamp value (as a string) to write to both columns.
                         Defaults to the epoch sentinel '1970-01-01'. Operators
                         can override (e.g., to park a watermark at a specific
                         dim ratification time), but NULL is INVALID and will
                         trip the registry_job not_null tests on the next run.

    Usage (typical — via `dbt run-operation`, NOT in a model SQL file):

        dbt run-operation reset_metadata_recency --args '{
            "dimension_name": "events_metadata",
            "consumer_model": "decoded_events",
            "chains": ["base", "tempo"]
        }' --target prod

    Pre- and post-state are logged via `log(..., info=true)` so operator runs
    leave an audit trail in the dbt log. Always inspect pre-state to confirm
    the chain/consumer scope before letting the UPDATE land.

    Cross-ref:
      - Schema invariant: `models/registries/int_metadata_recency.sql` header.
      - Post-hook sibling: `macros/snowflake/hooks/update_metadata_recency.sql`
        — same WHERE-clause shape; line 104 keys advance on the sentinel.
      - Catalyst: today's Path C2 Step 3 operational reset deviated from the
        invariant by writing NULL to `last_synced_at`. The registry_job
        not_null test correctly caught it; Samir's corrective UPDATE restored
        the sentinel. This macro removes the temptation to handcraft the
        UPDATE next time.
-#}

{%- if target_value is none or target_value == '' or target_value == 'NULL' or target_value == 'null' -%}
    {%- do exceptions.raise_compiler_error("reset_metadata_recency: target_value MUST be a non-null timestamp string. NULL violates the schema invariant — use '1970-01-01' for an epoch reset.") -%}
{%- endif -%}

{%- if dimension_name is none or dimension_name == '' -%}
    {%- do exceptions.raise_compiler_error("reset_metadata_recency: dimension_name is required.") -%}
{%- endif -%}

{%- if consumer_model is none or consumer_model == '' -%}
    {%- do exceptions.raise_compiler_error("reset_metadata_recency: consumer_model is required.") -%}
{%- endif -%}

{%- if not execute -%}
    {{ return('') }}
{%- endif -%}

{%- set lowered_chains = chains | map('lower') | list -%}
{%- set chain_filter -%}
    {%- if lowered_chains | length > 0 -%}
        AND chain IN ({{ "'" ~ (lowered_chains | join("', '")) ~ "'" }})
    {%- endif -%}
{%- endset -%}

{%- set pre_query -%}
    SELECT
        COUNT(*) AS rows_in_scope,
        SUM(CASE WHEN synced_through_ts = '{{ target_value }}'::TIMESTAMP_NTZ THEN 1 ELSE 0 END) AS already_at_target,
        SUM(CASE WHEN last_synced_at IS NULL THEN 1 ELSE 0 END) AS null_last_synced_at
    FROM CORE.REGISTRY.METADATA_RECENCY
    WHERE dimension_name = '{{ dimension_name }}'
      AND consumer_model = '{{ consumer_model }}'
      {{ chain_filter }}
{%- endset -%}

{%- set pre_result = run_query(pre_query) -%}
{%- if pre_result and pre_result.rows | length > 0 -%}
    {%- set pre_row = pre_result.rows[0] -%}
    {{ log("reset_metadata_recency: dimension_name='" ~ dimension_name ~ "' consumer_model='" ~ consumer_model ~ "' chains=" ~ chains ~ " target_value='" ~ target_value ~ "'", info=true) }}
    {{ log("  pre-state: rows_in_scope=" ~ pre_row[0] ~ "  already_at_target=" ~ pre_row[1] ~ "  null_last_synced_at=" ~ pre_row[2], info=true) }}
{%- else -%}
    {{ log("reset_metadata_recency: pre-state query returned no result — proceeding with caution.", info=true) }}
{%- endif -%}

{%- set update_query -%}
    UPDATE CORE.REGISTRY.METADATA_RECENCY
    SET synced_through_ts = '{{ target_value }}'::TIMESTAMP_NTZ,
        last_synced_at    = '{{ target_value }}'::TIMESTAMP_NTZ
    WHERE dimension_name = '{{ dimension_name }}'
      AND consumer_model = '{{ consumer_model }}'
      {{ chain_filter }}
{%- endset -%}

{%- do run_query(update_query) -%}

{%- set post_query -%}
    SELECT
        COUNT(*) AS rows_in_scope,
        SUM(CASE WHEN synced_through_ts = '{{ target_value }}'::TIMESTAMP_NTZ
                  AND last_synced_at    = '{{ target_value }}'::TIMESTAMP_NTZ THEN 1 ELSE 0 END) AS coherent_at_target,
        SUM(CASE WHEN last_synced_at IS NULL THEN 1 ELSE 0 END) AS null_last_synced_at
    FROM CORE.REGISTRY.METADATA_RECENCY
    WHERE dimension_name = '{{ dimension_name }}'
      AND consumer_model = '{{ consumer_model }}'
      {{ chain_filter }}
{%- endset -%}

{%- set post_result = run_query(post_query) -%}
{%- if post_result and post_result.rows | length > 0 -%}
    {%- set post_row = post_result.rows[0] -%}
    {{ log("  post-state: rows_in_scope=" ~ post_row[0] ~ "  coherent_at_target=" ~ post_row[1] ~ "  null_last_synced_at=" ~ post_row[2], info=true) }}
    {%- if post_row[2] | int > 0 -%}
        {{ log("  WARNING: " ~ post_row[2] ~ " rows still have last_synced_at IS NULL after reset — investigate.", info=true) }}
    {%- endif -%}
{%- endif -%}

{% endmacro %}
