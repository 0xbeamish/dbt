{{ config(
    materialized='incremental',
    unique_key=["dimension_name", "consumer_model", "chain"],
    incremental_strategy="merge",
    merge_exclude_columns=["synced_through_ts", "last_synced_at"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="CORE",
    schema="REGISTRY",
    alias="metadata_recency",
    tags=["registry", "protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_registry", false),
    group="registry"
) }}

-- Tracks how current each consuming model is with respect to upstream dimensions.
-- Each row represents one consumer-dimension-chain relationship.
--
-- Chain-level tracking: Each chain has its own synced_through_ts watermark so that
-- only_run_chains runs update only the processed chains, and unprocessed chains
-- retain their older watermark for correct new-event detection on subsequent runs.
--
-- Used by compile-time detection macros to identify newly registered dimension entries
-- that haven't been processed yet (effective_start_ts > synced_through_ts).
--
-- SCHEMA INVARIANT: last_synced_at IS NEVER NULL.
--   - On model insert (this file): default = '1970-01-01'::TIMESTAMP_NTZ — the
--     "never synced" sentinel ("epoch 0"). Pairs with the matching
--     synced_through_ts='1970-01-01' watermark to mark the row as awaiting first
--     per-chain rebuild.
--   - On post-hook advance (update_metadata_recency macro): set to
--     CURRENT_TIMESTAMP(). See macros/snowflake/hooks/update_metadata_recency.sql.
--   - On manual reset: MUST use '1970-01-01'::TIMESTAMP_NTZ. NULL is INVALID and
--     will trip the registry_job not_null test. The post-hook's "always advance
--     new/epoch chains" branch keys on the epoch sentinel
--     (update_metadata_recency.sql:104) — setting NULL on reset both violates the
--     invariant and silently breaks new-chain detection on the next post-hook run.
--   - Canonical reset shape: the forthcoming reset_metadata_recency macro
--     (nextgen_dbt/macros/registries/) will be the single source of truth for any
--     operator-driven watermark reset. Until that lands, manual UPDATEs MUST set
--     both columns to '1970-01-01'::TIMESTAMP_NTZ together.
--
-- OWNERSHIP:
--   This model only INSERTs new consumer-dimension-chain triples with epoch defaults.
--   synced_through_ts and last_synced_at are owned by the post-hook on consuming
--   models (e.g. decoded_events) — they are the only thing that updates these columns.
--
--   merge_exclude_columns ensures a re-run of this model never overwrites real values
--   with the epoch defaults. Without it, `dbt run -s int_metadata_recency` would reset
--   both columns to '1970-01-01', making it look like consumers never ran.
--
--   full_refresh is disabled for the same reason (same pattern as SCD2 dimensions).
--
-- To add a new consumer-dimension pair: add rows to the SELECT below and run this model.
-- New chains added to evm_chains_config() are automatically picked up on next run.

{%- set chains = evm_chains_config() -%}
{%- set active_chains = [] -%}
{%- for chain in chains -%}
    {%- if chain.enabled_facts | length > 0 -%}
        {%- do active_chains.append(chain) -%}
    {%- endif -%}
{%- endfor -%}

{% for chain in active_chains %}
select
    'events_metadata' as dimension_name,
    'decoded_events' as consumer_model,
    '{{ chain.name }}' as chain,
    '1970-01-01'::timestamp_ntz as synced_through_ts,
    '1970-01-01'::timestamp_ntz as last_synced_at
{% if not loop.last %}union all{% endif %}
{% endfor %}

union all

{% for chain in active_chains %}
select
    'events_metadata' as dimension_name,
    'token_transfers' as consumer_model,
    '{{ chain.name }}' as chain,
    '1970-01-01'::timestamp_ntz as synced_through_ts,
    '1970-01-01'::timestamp_ntz as last_synced_at
{% if not loop.last %}union all{% endif %}
{% endfor %}

{#- SVM stablecoin detection recency rows — generated from svm_chains_config().
    consumer_model matches the bronze model's logical identity
    ({chain}_{fact_type}) so operators grepping metadata_recency can trace back
    to a specific bronze model. -#}
{%- for chain in svm_chains_config() -%}
  {%- if 'stablecoin_token_transfers' in chain.enabled_facts %}
union all
select 'stablecoin_contracts' as dimension_name, '{{ chain.name }}_stablecoin_token_transfers' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
  {%- endif %}
  {%- if 'stablecoin_address_balances' in chain.enabled_facts %}
union all
select 'stablecoin_contracts' as dimension_name, '{{ chain.name }}_stablecoin_address_balances' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
  {%- endif %}
{%- endfor %}

{#- Metrics-mart Phase 1.4 — token_transfer_metrics consumer rows for stablecoin_contracts.
    The mart-level cube detection is dim-level (not chain-level) — processed_chains=[] in
    the post-hook advances every chain's watermark on successful runs. Per-chain rows are
    still emitted (matches dimension/consumer/chain registry shape); they advance together.
    Generated over the EVM active chains since the cube reads vw_evm_token_transfers_labeled. -#}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, 'transfer_metrics_chain_contract_transfer_type' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}

{#- Metrics-mart Phase 1.2 — token_address_metrics consumer rows for stablecoin_contracts.
    Sibling watermark to token_transfer_metrics; advances independently so enabling detection
    on one cube doesn't force the other's backfill. Same EVM-active-chains generation + dim-level
    semantics (processed_chains=[] in the post-hook). -#}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, 'transfer_metrics_chain_contract_address_transfer_type' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}

{#- Metrics-mart Phase 1.3 — five grain-gap cubes consumer rows for stablecoin_contracts.
    Each cube has an independent sibling watermark so enabling detection on one doesn't
    force backfill on the others. Same EVM-active-chains generation + dim-level semantics
    (processed_chains=[] in the post-hook) as the §1.1 / §1.2 cubes. -#}
{%- for cube_consumer in [
    'transfer_metrics_chain_contract',
    'transfer_metrics_chain_asset_class',
    'transfer_metrics_chain_asset_class_transfer_type',
    'transfer_metrics_symbol_transfer_type',
    'transfer_metrics_symbol'
] %}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, '{{ cube_consumer }}' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}
{%- endfor %}

{#- Metrics-mart Phase 1.9 — twelve weekly + monthly rollup cubes consumer rows for stablecoin_contracts.
    Same independence + observability rationale as Phase 1.3. Rollup cubes do not run
    the §1.4 detection bridge (the natural 49-day weekly / 92-day monthly lookback
    absorbs in-window reclassifications; older reclassifications follow the chain-grain
    operational stance — full-refresh required). The post-hook update_metadata_recency
    is RETAINED for run-health observability — operators need a per-cube anchor in the
    registry to answer "when did this cube last successfully complete." -#}
{%- for cube_consumer in [
    'weekly_transfer_metrics_chain_contract_transfer_type',
    'weekly_transfer_metrics_chain_contract',
    'weekly_transfer_metrics_chain_asset_class',
    'weekly_transfer_metrics_chain_asset_class_transfer_type',
    'weekly_transfer_metrics_symbol_transfer_type',
    'weekly_transfer_metrics_symbol',
    'monthly_transfer_metrics_chain_contract_transfer_type',
    'monthly_transfer_metrics_chain_contract',
    'monthly_transfer_metrics_chain_asset_class',
    'monthly_transfer_metrics_chain_asset_class_transfer_type',
    'monthly_transfer_metrics_symbol_transfer_type',
    'monthly_transfer_metrics_symbol'
] %}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, '{{ cube_consumer }}' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}
{%- endfor %}

{#- Metrics-mart Phase 1.10 — entity-grain spatial-rollup cube consumer rows for stablecoin_contracts.
    Sibling watermark to the contract-grain / chain-grain / rollup family. Same independence +
    observability rationale (§1.4 detection bridge OMITTED — entity grain has no
    contract_address column on the target; older reclassifications follow the chain-grain
    full-refresh stance). The post-hook update_metadata_recency is RETAINED for
    run-health observability. -#}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, 'transfer_metrics_chain_protocol_transfer_type' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}

{#- Metrics-mart Phase 2.2 — supply cube consumer rows for stablecoin_contracts.
    Sibling watermark to the §1.1 / §1.2 / §1.3 / §1.10 family. The supply cube grain includes
    contract_address, so the §1.4 detection bridge applies (build_stablecoin_contract_date_pred_filter)
    — when a contract is reclassified as stablecoin retroactively, historical balance rows for
    that contract get backfilled at the supply grain too. Same independence + observability
    rationale (per-cube watermark advances independently). -#}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, 'supply_metrics_chain_contract' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}

{#- Metrics-mart Phase 5 entity-family cubes (chain × protocol; pure protocol — chainless;
    protocol × transfer_type — chainless, nextgen-only). 3 daily cubes + 6 dormant
    weekly/monthly rollups, all advancing watermarks per the §1.10 entity-grain
    operational stance (no bridge — entity grain has no contract_address). #}
{%- for cube_consumer in [
    'transfer_metrics_chain_protocol',
    'transfer_metrics_protocol',
    'transfer_metrics_protocol_transfer_type',
    'weekly_transfer_metrics_chain_protocol',
    'weekly_transfer_metrics_protocol',
    'weekly_transfer_metrics_protocol_transfer_type',
    'monthly_transfer_metrics_chain_protocol',
    'monthly_transfer_metrics_protocol',
    'monthly_transfer_metrics_protocol_transfer_type'
] %}
{%- for chain in active_chains %}
union all
select 'stablecoin_contracts' as dimension_name, '{{ cube_consumer }}' as consumer_model, '{{ chain.name }}' as chain, '1970-01-01'::timestamp_ntz as synced_through_ts, '1970-01-01'::timestamp_ntz as last_synced_at
{%- endfor %}
{%- endfor %}
