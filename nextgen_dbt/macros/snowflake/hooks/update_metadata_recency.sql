{% macro update_metadata_recency(dimension_name, consumer_model, dimension_fqn, processed_chains=[], enable_var=none, cadence='daily') %}
{#-
    Post-hook macro to update metadata recency after a consuming model completes.
    Shared by EVM and SVM consumers — callers MUST pass their own `enable_var`.

    Sets synced_through_ts to the current max(effective_start_ts) from the dimension,
    CLAMPED to the most recent completed cadence boundary for non-daily consumers.
    This ensures the next run can detect any dimension entries added after this point.

    Detection gate: When the enable_var is false, only new/epoch chains
    (synced_through_ts = '1970-01-01') have their watermarks advanced. Existing chains'
    watermarks stay frozen so pending dim changes accumulate until a detection run.
    This prevents silently skipping dim changes that haven't been processed yet.

    Cadence-aware advance (closes #3996): for weekly / monthly rollup consumers, the
    watermark advances no further than DATE_TRUNC('WEEK' | 'MONTH', CURRENT_DATE).
    Reason: the rollup's contract is "I have ratified all dim changes effective at
    or before the START of the current cadence period." A daily-cadence advance to
    MAX(effective_start_ts) would over-claim ratification of in-flight cadence
    periods that have not yet been closed by a cadence-completing run, and would
    perturb downstream sanity checks that compare the rollup's watermark to a
    cadence-bounded target. Daily consumers retain MAX(effective_start_ts) — there is
    no cadence period to clamp to. See plan §1.6 watermark-advance contract for the
    full rationale.

    Chain-level updates: When processed_chains is non-empty, only updates rows for
    those chains. When empty, updates all rows for the (dimension, consumer) pair.

    If the recency table doesn't exist yet, skips the update silently.
    To initialize: dbt run -s int_metadata_recency

    Args:
        dimension_name: A logical slice label used as the discriminator in
                        CORE.REGISTRY.metadata_recency (e.g., 'events_metadata',
                        'stablecoin_contracts'). This may describe a SUBSET of the
                        base dim — e.g., 'stablecoin_contracts' is the
                        stablecoin-filtered view of the shared `protocol_contracts`
                        dim (FQN below). The label and FQN intentionally differ.
        consumer_model: Downstream model that consumed it (e.g., 'decoded_events',
                        'solana_token_transfers').
        dimension_fqn:  Fully qualified name of the gold dimension
                        (e.g., 'GOLD.EVENTS_METADATA.events',
                         'GOLD.PROTOCOLS_METADATA.protocol_contracts').
        processed_chains: List of chain names that were processed (empty = all).
        enable_var: Name of the dbt var that gates detection for this caller.
                    REQUIRED — no default, because this macro is shared across
                    VMs (EVM: 'enable_event_detection', SVM: 'enable_stablecoin_detection').
        cadence: 'daily' (default), 'weekly', or 'monthly'. Controls the watermark
                 clamp described above. Rollup cubes (§1.9) MUST pass 'weekly' or
                 'monthly' to match their grain. New cadences require both a macro
                 update and a §1.6 contract-doc update.

    NOTE: Uses hardcoded FQNs because post-hooks execute as raw SQL in
    EXECUTE IMMEDIATE blocks where {{ ref() }} does not resolve.
    These FQNs match the database/schema config in dbt_project.yml.
-#}
{%- if enable_var is none -%}
    {%- do exceptions.raise_compiler_error("update_metadata_recency: enable_var is required. Pass 'enable_event_detection' (EVM) or 'enable_stablecoin_detection' (SVM).") -%}
{%- endif -%}

{%- set valid_cadences = ['daily', 'weekly', 'monthly'] -%}
{%- if cadence not in valid_cadences -%}
    {%- do exceptions.raise_compiler_error("update_metadata_recency: cadence must be one of " ~ valid_cadences ~ ". Got: '" ~ cadence ~ "'") -%}
{%- endif -%}

{%- set enable_detection = var(enable_var, false) -%}

EXECUTE IMMEDIATE $$
DECLARE
    table_exists BOOLEAN;
BEGIN
    -- Check if recency table exists
    SELECT COUNT(*) > 0 INTO table_exists
    FROM CORE.INFORMATION_SCHEMA.TABLES
    WHERE TABLE_SCHEMA = 'REGISTRY' AND TABLE_NAME = 'METADATA_RECENCY';

    IF (table_exists) THEN
        UPDATE CORE.REGISTRY.metadata_recency
        SET synced_through_ts = (
                SELECT
                {%- if cadence == 'weekly' %}
                    LEAST(
                        COALESCE(MAX(effective_start_ts), '1970-01-01'::TIMESTAMP_NTZ),
                        DATE_TRUNC('WEEK', CURRENT_DATE())::TIMESTAMP_NTZ
                    )
                {%- elif cadence == 'monthly' %}
                    LEAST(
                        COALESCE(MAX(effective_start_ts), '1970-01-01'::TIMESTAMP_NTZ),
                        DATE_TRUNC('MONTH', CURRENT_DATE())::TIMESTAMP_NTZ
                    )
                {%- else %}
                    COALESCE(MAX(effective_start_ts), '1970-01-01'::TIMESTAMP_NTZ)
                {%- endif %}
                FROM {{ dimension_fqn }}
                WHERE is_current = TRUE
            ),
            last_synced_at = CURRENT_TIMESTAMP()
        WHERE dimension_name = '{{ dimension_name }}'
          AND consumer_model = '{{ consumer_model }}'
          {%- if processed_chains | length > 0 %}
          AND chain IN ({{ "'" ~ (processed_chains | join("', '")) ~ "'" }})
          {%- endif %}
          AND (
            synced_through_ts = '1970-01-01'::TIMESTAMP_NTZ  {# Always advance new/epoch chains #}
            {%- if enable_detection %}
            OR TRUE  {# Advance all chains when detection is active #}
            {%- endif %}
          );
    END IF;
END;
$$

{% endmacro %}
