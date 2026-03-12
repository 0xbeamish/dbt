{% set lookback_days = get_lookback_days() %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='token_transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="token_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    post_hook=["{{ set_clustering_key(['artemis_chain_id', 'block_date']) }}"],
    snowflake_warehouse=warehouse_size,
    database="CORE",
    schema="EVM",
    group="core"
) }}

-- CORE.EVM: Unified token transfers (standardization + classification + pricing in one pass)
--
-- Reads directly from decoded_events and applies:
--   1. Token transfer extraction + standardization (Transfer/Issue/Redeem)
--   2. Mint/burn detection + amount validation
--   3. Protocol contract classification (from/to address types)
--   4. Pricing enrichment (daily_token_prices_by_chain)
--
-- ADDRESS LABELS: NOT materialized here. Labels are volatile and resolved
-- at query time via views:
--   - vw_evm_token_transfers_labeled (current labels)
--   - vw_evm_token_transfers_asof (SCD2 temporal labels)

with downstream_hashes as (
    -- Cache existing hashes from target for change detection
    {% if is_incremental() %}
        select
            transaction_hash,
            event_index,
            artemis_chain_id,
            source_row_hash as existing_hash
        from {{ this }}
        where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
    {% else %}
        select
            null::varchar as transaction_hash,
            null::number as event_index,
            null::varchar as artemis_chain_id,
            null::varchar as existing_hash
        where false
    {% endif %}
),

token_transfers_raw as (
    -- Extract token transfers from decoded events
    -- Filters by is_token_transfer flag (from gold_events_metadata via decoded_events)
    -- data != '0x' still needed: signature-level flag can't capture empty log data
    -- Standardizes from/to/amount per event type
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        event_name,
        tx_from_address,
        decoded_log,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        source_row_hash as upstream_source_row_hash,

        -- STANDARDIZED FROM ADDRESS (Hybrid Standardization Logic)
        case
            when event_name = 'Transfer' then decoded_log:"from"::string
            when event_name = 'Issue' then '0x0000000000000000000000000000000000000000'
            when event_name = 'Redeem' then tx_from_address
            else decoded_log:"from"::string
        end as from_address_raw,

        -- STANDARDIZED TO ADDRESS
        case
            when event_name = 'Transfer' then decoded_log:"to"::string
            when event_name = 'Issue' then tx_from_address
            when event_name = 'Redeem' then '0x0000000000000000000000000000000000000000'
            else decoded_log:"to"::string
        end as to_address_raw,

        -- STANDARDIZED AMOUNT
        case
            when event_name = 'Transfer' then try_to_number(decoded_log:"value"::string)
            when event_name = 'Issue' then try_to_number(decoded_log:"amount"::string)
            when event_name = 'Redeem' then try_to_number(decoded_log:"_amount"::string)
            else try_to_number(decoded_log:"value"::string)
        end as amount_raw

    from {{ ref("fact_evm_decoded_events") }} de
    where de.is_token_transfer = true
        and de.data != '0x'
        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}
),

standardized_transfers as (
    -- Validate amounts, detect mint/burn, lowercase addresses, compute standardization hash
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        -1 as trace_index,
        contract_address,
        lower(from_address_raw) as from_address,
        lower(to_address_raw) as to_address,
        amount_raw,
        event_name,

        -- MINT/BURN DETECTION
        (
            event_name = 'Issue'
            or lower(from_address_raw) = '0x0000000000000000000000000000000000000000'
        ) as is_mint,
        (
            event_name = 'Redeem'
            or lower(to_address_raw) = '0x0000000000000000000000000000000000000000'
        ) as is_burn,

        artemis_chain_id,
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
            coalesce((event_name = 'Issue' or lower(from_address_raw) = '0x0000000000000000000000000000000000000000')::varchar, ''),
            coalesce((event_name = 'Redeem' or lower(to_address_raw) = '0x0000000000000000000000000000000000000000')::varchar, '')
        )) as source_row_hash

    from token_transfers_raw
    where amount_raw is not null
        and amount_raw > 0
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

        -- MINT/BURN FLAGS
        ct.is_mint,
        ct.is_burn,

        -- ADDRESS CLASSIFICATION
        ct.is_from_reserve_address,
        ct.is_to_reserve_address,
        ct.from_address_type,
        ct.from_address_subtype,
        ct.to_address_type,
        ct.to_address_subtype,

        -- TRANSFER CLASSIFICATION
        case
            when ct.is_mint then 'mint'
            when ct.is_from_reserve_address
                 and ct.from_address_type = 'treasury' then 'reserve_release'
            when ct.is_from_reserve_address
                 and ct.from_address_type = 'bridge' then 'bridge_inflow'
            when ct.is_burn then 'burn'
            when ct.is_to_reserve_address
                 and ct.to_address_type = 'treasury' then 'reserve_deposit'
            when ct.is_to_reserve_address
                 and ct.to_address_type = 'bridge' then 'bridge_outflow'
            else 'transfer'
        end as transfer_classification,

        -- SUPPLY IMPACT FLAGS
        ct.is_mint as is_supply_increase_mint,
        ct.is_from_reserve_address as is_supply_increase_release,
        ct.is_burn as is_supply_decrease_burn,
        ct.is_to_reserve_address as is_supply_decrease_deposit,

        -- METADATA
        ct.event_name,
        ct.artemis_chain_id,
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
),

filtered_transfers as (
    -- Hash dedup: only emit rows with new/changed final hash
    select ft.*
    from final_transfers ft
    left join downstream_hashes dh
        on ft.transaction_hash = dh.transaction_hash
        and ft.event_index = dh.event_index
        and ft.artemis_chain_id = dh.artemis_chain_id
    where
        {% if not is_incremental() %}
            1=1
        {% else %}
            dh.existing_hash is null
            or ft.source_row_hash != dh.existing_hash
        {% endif %}
)

select * from filtered_transfers
