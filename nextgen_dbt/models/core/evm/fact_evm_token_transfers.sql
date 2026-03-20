-- depends_on: {{ ref('fact_evm_events') }}

{# Full refresh protection: see fact_evm_decoded_events.sql for rationale #}
{% set _raw_lookback = get_lookback_days() %}
{% set _protected = flags.FULL_REFRESH and not var("allow_full_refresh_evm_core", false) %}
{% set lookback_days = 3 if (_protected and _raw_lookback is none) else _raw_lookback %}
{% set fully_backfill_chains = var('fully_backfill_chains', []) %}
{% set fully_backfill_events = var('fully_backfill_events', []) %}
{% set rules = token_transfer_extraction_config() %}

{# Chain control: config-enabled chains as default, only_run_chains as runtime override #}
{% set config_chains = token_transfers_enabled_chains() %}
{% set only_run_chains_var = var('only_run_chains', []) %}
{% set only_run_chains = only_run_chains_var if only_run_chains_var | length > 0 else config_chains %}

{# Execute-time detection: new/changed token transfer events since last sync #}
{# Runs BEFORE config block so detected topics flow to CTE filter #}
{% set detected_event_topics = [] %}
{% if is_incremental() and execute %}
    {%- set recency_relation = adapter.get_relation(
        database='CORE', schema='REGISTRY', identifier='metadata_recency'
    ) -%}

    {%- if recency_relation is not none -%}
        {%- if only_run_chains | length > 0 -%}
            {%- set missing_check_query -%}
                SELECT COUNT(*) FROM CORE.REGISTRY.metadata_recency
                WHERE dimension_name = 'events_metadata'
                  AND consumer_model = 'token_transfers'
                  AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
            {%- endset -%}
            {%- set found_count = run_query(missing_check_query).columns[0].values()[0] -%}
            {%- if found_count | int < only_run_chains | length -%}
                {{ log("", info=true) }}
                {{ log("  ⚠ WARNING: " ~ (only_run_chains | length - found_count | int) ~ " chain(s) missing from metadata_recency. Run: dbt run -s int_metadata_recency", info=true) }}
                {{ log("", info=true) }}
            {%- endif -%}
        {%- endif -%}

        {%- set recency_query -%}
            SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ)
            FROM CORE.REGISTRY.metadata_recency
            WHERE dimension_name = 'events_metadata'
              AND consumer_model = 'token_transfers'
              AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
              {%- if only_run_chains | length > 0 %}
              AND chain IN ({{ "'" ~ (only_run_chains | join("', '")) ~ "'" }})
              {%- endif %}
        {%- endset -%}
        {%- set recency_result = run_query(recency_query) -%}
        {%- set synced_through = recency_result.columns[0].values()[0] if recency_result | length > 0 else '1970-01-01' -%}
    {%- else -%}
        {%- set synced_through = '1970-01-01' -%}
    {%- endif -%}

    {%- set detection_skipped_reason = none -%}
    {%- if synced_through != '1970-01-01' and synced_through | string != '1970-01-01 00:00:00' -%}
        {%- set detection_check_query -%}
            SELECT
                COUNT(*) as detected_count,
                (SELECT COUNT(*) FROM {{ ref('gold_events_metadata') }} WHERE is_current = TRUE AND event_category = 'token_transfer') as total_dim_count,
                COUNT(DISTINCT effective_start_ts) as distinct_ts
            FROM {{ ref('gold_events_metadata') }}
            WHERE is_current = TRUE
              AND event_category = 'token_transfer'
              AND effective_start_ts > '{{ synced_through }}'
        {%- endset -%}
        {%- set check_result = run_query(detection_check_query) -%}
        {%- set detected_count = check_result.columns[0].values()[0] | int -%}
        {%- set total_dim_count = check_result.columns[1].values()[0] | int -%}
        {%- set distinct_ts_count = check_result.columns[2].values()[0] | int -%}

        {%- if detected_count == 0 -%}
            {#- Nothing to detect -#}
        {%- elif total_dim_count > 0 and detected_count > total_dim_count * 0.5 -%}
            {%- set detection_skipped_reason = 'dim_rebuild' -%}
        {%- elif detected_count > 10000 -%}
            {%- set detection_skipped_reason = 'too_many' -%}
        {%- else -%}
            {%- set new_events_query -%}
                SELECT topic_zero
                FROM {{ ref('gold_events_metadata') }}
                WHERE is_current = TRUE
                  AND event_category = 'token_transfer'
                  AND effective_start_ts > '{{ synced_through }}'
            {%- endset -%}
            {%- set new_events_result = run_query(new_events_query) -%}
            {%- if new_events_result | length > 0 -%}
                {%- set detected_event_topics = new_events_result.columns[0].values() | list -%}
            {%- endif -%}
        {%- endif -%}
    {%- endif -%}

    {{ log("", info=true) }}
    {{ log("============================================================", info=true) }}
    {{ log("TOKEN TRANSFERS: Model-Level Detection", info=true) }}
    {{ log("============================================================", info=true) }}
    {%- if only_run_chains | length > 0 %}
    {{ log("  ONLY RUN CHAINS: " ~ only_run_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if detection_skipped_reason == 'dim_rebuild' %}
    {{ log("  ⚠ DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " dim rows (" ~ (detected_count * 100 / total_dim_count) | round(0) ~ "%) changed — dim rebuild detected.", info=true) }}
    {{ log("    Timestamps: " ~ distinct_ts_count ~ " distinct. Proceeding with lookback-only. Post-hook will advance watermarks.", info=true) }}
    {%- elif detection_skipped_reason == 'too_many' %}
    {{ log("  ⚠ DETECTION SKIPPED: " ~ detected_count ~ "/" ~ total_dim_count ~ " events detected (safety cap: 10,000). Falling back to lookback-only.", info=true) }}
    {{ log("    For historical backfill, use fully_backfill_events.", info=true) }}
    {%- elif detected_event_topics | length > 0 %}
    {{ log("  DETECTED EVENTS: " ~ detected_event_topics | length ~ " topic_0s since " ~ synced_through, info=true) }}
    {%- else %}
    {{ log("  Detected events: None (synced through: " ~ synced_through ~ ")", info=true) }}
    {%- endif %}
    {%- if fully_backfill_chains | length > 0 %}
    {{ log("  BACKFILL CHAINS: " ~ fully_backfill_chains | join(", "), info=true) }}
    {%- endif %}
    {%- if fully_backfill_events | length > 0 %}
    {{ log("  BACKFILL EVENTS: " ~ fully_backfill_events | length ~ " topic_0s", info=true) }}
    {%- endif %}
    {{ log("============================================================", info=true) }}
    {{ log("", info=true) }}
{% endif %}

{# Combine forced + detected events for both pred filter and CTE filter #}
{% set all_backfill_events = fully_backfill_events + (detected_event_topics | list) %}

{{ config(
    alias="token_transfers",
    materialized="incremental",
    unique_key=["artemis_chain_id", "block_date"],
    incremental_strategy="delete+insert",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, fully_backfill_chains, all_backfill_events, only_run_chains)
    ],
    post_hook=[
        "{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}",
        update_metadata_recency('events_metadata', 'token_transfers', 'GOLD.EVENTS_METADATA.events', only_run_chains)
    ],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    enabled=true,
    full_refresh=var("allow_full_refresh_evm_core", false),
    tags=["evm_core", "protect_from_full_refresh"],
    database="GOLD",
    schema="EVM",
    group="evm_core"
) }}

-- CORE.EVM: Unified token transfers (standardization + classification + pricing in one pass)
--
-- Reads directly from decoded_events and applies:
--   1. Config-driven token transfer extraction (keyed by event_type)
--   2. Transfer category derivation (mint/burn/transfer from actual addresses)
--   3. Protocol contract classification (from/to address types)
--   4. Pricing enrichment (daily_token_prices_by_chain)
--
-- Forward-only: No target table scan (delete+insert handles partition replacement)
--
-- ADDRESS LABELS: NOT materialized here. Labels are volatile and resolved
-- at query time via views:
--   - vw_evm_token_transfers_labeled (current labels)
--   - vw_evm_token_transfers_asof (SCD2 temporal labels)

with token_transfers_raw as (
    -- Config-driven extraction from decoded events
    -- Joins dim directly for fresh classifications (not from decoded_events columns)
    -- This ensures reclassified events are picked up without re-decoding
    select
        de.block_timestamp,
        de.block_date,
        de.block_number,
        de.transaction_hash,
        de.transaction_index,
        de.event_index,
        de.contract_address,
        de.topic_0,
        ed.event_name,
        ed.event_type,
        de.tx_from_address,
        de.decoded_log,
        de.artemis_chain_id,
        de.chain,
        de.vm_type,
        de.source_system,
        de.ingested_at,
        de.source_row_hash as upstream_source_row_hash,

        -- CONFIG-DRIVEN EXTRACTION (keyed by event_type from dim)
        {{ build_token_transfer_extraction('from_expr', rules) }} as from_address_raw,
        {{ build_token_transfer_extraction('to_expr', rules) }} as to_address_raw,
        {{ build_token_transfer_extraction('amount_expr', rules) }} as amount_raw

    from {{ ref("fact_evm_decoded_events") }} de
    inner join {{ ref("gold_events_metadata") }} ed
        on de.topic_0 = ed.topic_zero
        and de.indexed_topic_count = ed.indexed_topic_count
        and ed.is_current = true
    where ed.event_category = 'token_transfer'
        and de.has_event_data
        and {{ build_chain_event_date_cte_filter(lookback_days, fully_backfill_chains, all_backfill_events, detect_new_chains=true, detect_new_events=false, only_run_chains=only_run_chains) }}
),

standardized_transfers as (
    -- Validate amounts, derive transfer_category, lowercase addresses, compute standardization hash
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        -1 as trace_index,
        contract_address,
        topic_0,
        lower(from_address_raw) as from_address,
        lower(to_address_raw) as to_address,
        amount_raw,
        event_name,
        event_type,

        -- TRANSFER CATEGORY (derived from actual addresses after extraction)
        case
            when event_type = 'nonstandard_mint'
                or lower(from_address_raw) = '0x0000000000000000000000000000000000000000'
                then 'mint'
            when event_type = 'nonstandard_burn'
                or lower(to_address_raw) = '0x0000000000000000000000000000000000000000'
                then 'burn'
            else 'transfer'
        end as transfer_category,

        artemis_chain_id,
        chain,
        vm_type,
        source_system,
        ingested_at,

        -- Standardization hash: upstream + standardization fields
        md5(concat_ws('|',
            upstream_source_row_hash,
            lower(from_address_raw),
            lower(to_address_raw),
            coalesce(amount_raw::varchar, ''),
            coalesce(event_name, ''),
            coalesce(event_type, '')
        )) as source_row_hash

    from token_transfers_raw
    -- is_valid_transfer: exclude zero-value spam and NULL from failed/unrecognized extractions
    where amount_raw is not null and amount_raw > 0
),

from_address_classification as (
    select
        st.*,
        pc_from.contract_type as from_address_type,
        pc_from.contract_subtype as from_address_subtype,
        (
            pc_from.contract_address is not null
            and pc_from.parent_contract_address = st.contract_address
            and pc_from.contract_type in ('treasury', 'bridge')
        ) as is_from_reserve_address
    from standardized_transfers st
    left join {{ ref("gold_protocol_contracts") }} pc_from
        on lower(st.from_address) = lower(pc_from.contract_address)
        and st.artemis_chain_id = pc_from.artemis_chain_id
        and pc_from.is_current = true
),

address_classification as (
    select
        tt.*,
        pc_to.contract_type as to_address_type,
        pc_to.contract_subtype as to_address_subtype,
        (
            pc_to.contract_address is not null
            and pc_to.parent_contract_address = tt.contract_address
            and pc_to.contract_type in ('treasury', 'bridge')
        ) as is_to_reserve_address
    from from_address_classification tt
    left join {{ ref("gold_protocol_contracts") }} pc_to
        on lower(tt.to_address) = lower(pc_to.contract_address)
        and tt.artemis_chain_id = pc_to.artemis_chain_id
        and pc_to.is_current = true
),

chain_metadata as (
    select
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

prices as (
    select
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        on p.coingecko_id = c.chain_ecosystem_id
),

final_transfers as (
    select
        -- CORE TRANSFER IDENTIFIERS
        ct.block_timestamp,
        ct.block_date,
        ct.block_number,
        ct.transaction_hash,
        ct.transaction_index,
        ct.event_index,
        ct.trace_index,

        -- ADDRESSES
        ct.contract_address,
        ct.from_address,
        ct.to_address,

        -- AMOUNTS (raw + pricing)
        ct.amount_raw,
        ct.amount_raw / pow(10, coalesce(p.decimals, 18)) as amount_native,
        (ct.amount_raw / pow(10, coalesce(p.decimals, 18))) * coalesce(p.price, 0) as amount_usd,
        coalesce(p.price, 0) as price_usd,
        coalesce(p.symbol, 'UNMAPPED') as token_symbol,
        'token' as transfer_type,

        -- TRANSFER CATEGORY (row-level: mint/burn/transfer)
        ct.transfer_category,

        -- ADDRESS CLASSIFICATION
        ct.is_from_reserve_address,
        ct.is_to_reserve_address,
        ct.from_address_type,
        ct.from_address_subtype,
        ct.to_address_type,
        ct.to_address_subtype,

        -- TRANSFER CLASSIFICATION (extended: includes reserve/bridge flows)
        case
            when ct.transfer_category = 'mint' then 'mint'
            when ct.is_from_reserve_address
                 and ct.from_address_type = 'treasury' then 'reserve_release'
            when ct.is_from_reserve_address
                 and ct.from_address_type = 'bridge' then 'bridge_inflow'
            when ct.transfer_category = 'burn' then 'burn'
            when ct.is_to_reserve_address
                 and ct.to_address_type = 'treasury' then 'reserve_deposit'
            when ct.is_to_reserve_address
                 and ct.to_address_type = 'bridge' then 'bridge_outflow'
            else 'transfer'
        end as transfer_classification,

        -- SUPPLY IMPACT FLAGS
        ct.transfer_category = 'mint' as is_supply_increase_mint,
        ct.is_from_reserve_address as is_supply_increase_release,
        ct.transfer_category = 'burn' as is_supply_decrease_burn,
        ct.is_to_reserve_address as is_supply_decrease_deposit,

        -- METADATA
        ct.topic_0,
        ct.event_name,
        ct.event_type,
        ct.artemis_chain_id,
        ct.chain,
        ct.vm_type,
        ct.source_system,
        ct.ingested_at,

        -- HASH: standardization + classification + pricing
        md5(concat_ws('|',
            ct.source_row_hash,
            coalesce(ct.from_address_type, ''),
            coalesce(ct.from_address_subtype, ''),
            coalesce(ct.to_address_type, ''),
            coalesce(ct.to_address_subtype, ''),
            coalesce(ct.is_from_reserve_address::varchar, ''),
            coalesce(ct.is_to_reserve_address::varchar, ''),
            {{ normalize_numeric_for_hash('p.price', precision=18) }},
            coalesce(p.decimals::varchar, ''),
            coalesce(p.symbol::varchar, '')
        )) as source_row_hash

    from address_classification ct
    left join prices p
        on ct.block_date = p.date
        and lower(ct.contract_address) = lower(p.contract_address)
        and ct.artemis_chain_id = p.artemis_chain_id
)

select * from final_transfers
