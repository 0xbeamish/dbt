{# Set configuration variables #}
{% set lookback_days = get_lookback_days() %}
{% set decode_udf_version = var('decode_udf_version', 'v5.0') %}
{% set force_full_chains = var('force_full_chains', []) %}
{% set force_full_events = var('force_full_events', []) %}

{{ config(
    alias="decoded_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_chain_event_date_pred_filter(lookback_days, force_full_chains, force_full_events)
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_MEDIUM', 'NEXTGEN_EVM_2XL')],
    post_hook=[update_evm_chain_event_registry()],
    snowflake_warehouse='NEXTGEN_EVM_MEDIUM',
    database="CORE",
    schema="EVM",
    group="core"
) }}

-- Decoded EVM event logs
--
-- Incremental strategy:
--   1. registry_data: Load known chains+events from registry (prevents false "new" detection)
--   2. downstream_hashes: Cache existing hashes from target for comparison
--   3. events: Load from upstream with runtime filter adaptation:
--      - NEW_CHAIN/NEW_EVENT: Full historical load (detected via LEFT JOIN miss to registry)
--      - FORCED_CHAIN/FORCED_EVENT: Full historical load (explicit override via vars)
--      - EXISTING: Lookback window only
--   4. events_with_dim_hash: Join dimension, compute pre-enrichment hash
--   5. pre_filtered_events: Filter before UDF (hash changed or new)
--   6. decoded_events: Call UDF on filtered rows
--   7. filtered_decoded_events: Filter after UDF (hash changed or new)
--
-- Post-hook: Updates int_evm_chain_event_registry with newly processed chain+event combinations

with registry_data as (
    -- Permanent registry of all chain+event combinations ever processed
    select
        artemis_chain_id,
        topic_0,
        indexed_topic_count
    from {{ ref('int_evm_chain_event_registry') }}
),

existing_chains as (
    -- Chains previously processed
    select distinct artemis_chain_id
    from registry_data
),

existing_event_signatures as (
    -- Event signatures previously processed (registry-based, not lookback-based)
    select distinct
        topic_0,
        indexed_topic_count,
        artemis_chain_id
    from registry_data
),

forced_chains as (
    -- Chains to force full reload: --vars '{"force_full_chains": ["ethereum"]}'
    {% if force_full_chains|length > 0 %}
    select chain from (values {{ "'" ~ (force_full_chains | map('lower') | list | join("'), ('")) ~ "'" }}) as t(chain)
    {% else %}
    select null::varchar as chain where false
    {% endif %}
),

downstream_hashes as (
    -- Cache hashes from target table ONCE (avoids scanning {{ this }} twice for two-stage filtering)
    {% if is_incremental() %}
        select
            transaction_hash,
            event_index,
            artemis_chain_id,
            topic_0,
            indexed_topic_count,
            pre_enrichment_hash as existing_pre_enrichment_hash,  -- For pre-UDF filter (stage 5)
            source_row_hash as existing_final_hash                -- For post-UDF filter (stage 7)
        from {{ this }}
        where
            {{ build_chain_event_date_cte_filter(lookback_days, force_full_chains, force_full_events) }}
    {% else %}
        -- Full refresh: empty CTE with matching schema so LEFT JOINs return NULL (all rows pass)
        select
            null::varchar as transaction_hash,
            null::number as event_index,
            null::varchar as artemis_chain_id,
            null::varchar as topic_0,
            null::number as indexed_topic_count,
            null::varchar as existing_pre_enrichment_hash,
            null::varchar as existing_final_hash
        where false
    {% endif %}
),

events as (
    -- Load events with runtime filter adaptation
    -- LEFT JOINs to registry determine chain/event status at runtime
    -- WHERE clause applies lookback filter only to existing chain+event combinations
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,
        e.tx_from_address,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash,
        e.has_override,  -- Boolean flag for override presence
        e.override_event_type,  -- Type of override (e.g., 'genesis_transfer')
        e.override_decoded_log,  -- Pre-computed decoded log (bypasses UDF when has_override is true)
        array_size(e.topics) - 1 as indexed_topic_count,
        -- Classification mirrors the WHERE clause logic for observability
        -- Note: forced_chains uses JOIN (maps human-readable names), forced_events uses IN (direct hash match)
        case
            when ec.artemis_chain_id is null then 'NEW_CHAIN'
            when ees.topic_0 is null then 'NEW_EVENT'
            when fc.chain is not null then 'FORCED_CHAIN'
            {% if force_full_events|length > 0 %}
            when e.topic_0 in ({{ get_forced_event_topics_sql(force_full_events) }}) then 'FORCED_EVENT'
            {% endif %}
            else 'EXISTING'
        end as load_classification
    from {{ ref("fact_evm_events") }} e
    left join existing_chains ec
        on e.artemis_chain_id = ec.artemis_chain_id
    left join existing_event_signatures ees
        on e.topic_0 = ees.topic_0
        and array_size(e.topics) - 1 = ees.indexed_topic_count
        and e.artemis_chain_id = ees.artemis_chain_id
    left join forced_chains fc
        on e.chain = fc.chain
    where {{ build_chain_event_date_cte_filter(
        lookback_days,
        force_full_chains,
        force_full_events,
        table_alias='e',
        existing_chain_col='ec.artemis_chain_id',
        existing_event_col='ees.topic_0',
        forced_chain_col='fc.chain'
    ) }}
),

events_with_dim_hash as (
    -- Join dimension and compute pre-enrichment hash (before UDF call)
    select
        e.*,
        ed.event_name,
        ed.event_info,
        -- Pre-enrichment hash: upstream + dimension + UDF version (excludes UDF output)
        md5(concat_ws('|',
            e.source_row_hash,
            coalesce(ed.event_name::varchar, ''),
            coalesce(ed.event_info::varchar, ''),
            '{{ decode_udf_version }}'
        )) as pre_enrichment_hash
    from events e
    -- INNER JOIN: Only decode events with known signatures in dim_events_silver
    inner join PC_DBT_DB.PROD.dim_events_silver ed
        on e.topic_0 = ed.topic_zero
        and e.indexed_topic_count = ed.indexed_topic_count
),

pre_filtered_events as (
    -- Filter BEFORE UDF: only rows with new/changed pre-enrichment hash
    select ewdh.*
    from events_with_dim_hash ewdh
    left join downstream_hashes dh
        on ewdh.transaction_hash = dh.transaction_hash
        and ewdh.event_index = dh.event_index
        and ewdh.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            dh.existing_pre_enrichment_hash is null
            or ewdh.pre_enrichment_hash != dh.existing_pre_enrichment_hash
        {% endif %}
),

decoded_events as (
    -- Call UDF on pre-filtered rows only
    -- Override handling: If has_override=true, use override_decoded_log instead of calling UDF
    select
        e.block_number,
        e.block_timestamp,
        e.block_date,
        e.transaction_hash,
        e.transaction_index,
        e.event_index,
        e.contract_address,
        e.topic_0,
        e.topics,
        e.topic_data,
        e.data,
        e.tx_to_address,
        e.tx_from_address,
        e.artemis_chain_id,
        e.chain,
        e.vm_type,
        e.source_system,
        e.ingested_at,
        e.source_row_hash as upstream_source_row_hash,
        e.indexed_topic_count,
        e.event_name,
        e.event_info,
        e.pre_enrichment_hash,
        e.load_classification,
        e.has_override,
        e.override_event_type,
        e.override_decoded_log,
        -- Decode event log: Use override if has_override is true, otherwise call UDF
        -- IFF ensures UDF is NOT called when override exists (unlike COALESCE which evaluates all args)
        iff(
            e.has_override = true,
            null,
            pc_dbt_db.prod.decode_evm_event_log_v5(e.event_info, e.data, e.topics)
        ) as _udf_result,
        -- Extract decoded_log: prefer override, fallback to UDF result
        iff(
            e.has_override = true,
            e.override_decoded_log,
            _udf_result[0]
        ) as decoded_log,
        -- Decode status: true if has_override is true, otherwise from UDF
        iff(
            e.has_override = true,
            true,
            _udf_result[1]::boolean
        ) as decoded_log_status,
        -- Final hash: pre_enrichment_hash + decoded output
        md5(concat_ws('|',
            e.pre_enrichment_hash,
            coalesce(iff(e.has_override = true, e.override_decoded_log, _udf_result[0])::varchar, ''),
            coalesce(iff(e.has_override = true, 'true', _udf_result[1]::varchar), '')
        )) as source_row_hash
    from pre_filtered_events e
),

filtered_decoded_events as (
    -- Filter AFTER UDF: only rows with new/changed final hash
    select de.*
    from decoded_events de
    left join downstream_hashes dh
        on de.transaction_hash = dh.transaction_hash
        and de.event_index = dh.event_index
        and de.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            dh.existing_final_hash is null
            or de.source_row_hash != dh.existing_final_hash
        {% endif %}
)

select
    *,
    -- Token transfer detection: Transfer (with data) or USDT Issue/Redeem
    (
        (event_name = 'Transfer' and data != '0x')
        or event_name in ('Issue', 'Redeem')
    ) as is_token_transfer,
    current_timestamp() as processed_at,
    '{{ invocation_id }}' as dbt_invocation_id
from filtered_decoded_events
