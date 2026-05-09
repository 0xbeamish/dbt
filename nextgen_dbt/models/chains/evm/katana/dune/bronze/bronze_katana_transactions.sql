{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_transactions",
    materialized="incremental",
    unique_key="block_date",
    incremental_strategy="delete+insert",
    incremental_predicates=[build_date_pred_filter(lookback_days, 'block_date')],
    post_hook=["{{ set_clustering_key(['block_date']) }}"],
    snowflake_warehouse='NEXTGEN_KATANA_SMALL',
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_KATANA_SMALL', 'NEXTGEN_KATANA_XL')],
    full_refresh=var("allow_full_refresh_chains", false),
    database="BRONZE",
    schema="KATANA",
    group="katana"
) }}

-- Bronze layer: Provider normalization (Dune) + address normalization + row hashing
-- No NULL-padding: Only columns that exist in RAW are output
-- Dune provides VALUE_BINARY as hex string for precise value conversion
-- Katana-specific (vs canonical EVM): OP-Stack L1 settlement fields + ZK-stack batch coords
-- packed into additional_chain_metadata. No fee_payer (that's a kaia/Klaytn-only concept).
-- Katana tx_type: Klaytn-specific string types (TxTypeLegacyTransaction, etc.) → numeric

with raw_transactions as (
    select * from {{ ref("raw_katana_transactions") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

chain_assignment as (
    select
        artemis_chain_id,
        chain,
        vm_type
    from {{ ref("gold_chains_metadata") }}
    where chain = 'katana'
        and is_current = true
),

-- Precompute hex→number conversion for Dune's value_binary field.
--
-- BUG FIX: The original code used try_to_number('0x' || hex_string, 16). In Snowflake,
-- the numeric second arg is PRECISION (max digits), not base-16. This silently returned
-- NULL for all rows, and coalesce(..., 0) masked the failure — making all values 0.
--
-- Additionally, Snowflake's hex format string ('XXX...') is capped at 38 characters,
-- but Dune's value_binary is always 64 chars (zero-padded uint256). We strip leading
-- zeros with ltrim to bring the length under 38, then use repeat('X', len) as the
-- format string. Safe for all real-world values (overflow only at ~3.4e27 ETH).
converted_values as (
    select
        *,
        try_to_number(
            nullif(ltrim(nullif(trim(value_binary), ''), '0'), ''),
            repeat('X', greatest(length(nullif(ltrim(nullif(trim(value_binary), ''), '0'), '')), 1))
        ) as value_wei  -- NULL when value_binary is NULL, empty, or all zeros
    from raw_transactions
)

select
    -- Core transaction fields
    rt.block_number::number(38,0) as block_number,
    convert_timezone('America/Los_Angeles', 'UTC', rt.block_time)::timestamp_ntz(9) as block_timestamp,
    rt.block_date::date as block_date,
    lower(rt.hash_hex)::varchar(16777216) as transaction_hash,
    lower(rt.from_hex)::varchar(16777216) as from_address,
    lower(rt.to_hex)::varchar(16777216) as to_address,
    case
        when length(rt.data_hex) >= 10 then substring(rt.data_hex, 1, 10)
        else null
    end::varchar(16777216) as origin_function_signature,
    -- Value conversions: Dune provides VALUE_BINARY as 64-char zero-padded hex string
    -- Converted to Wei in the converted_values CTE, then to native token units here
    (coalesce(rt.value_wei, 0)::float / 1e18)::float as value,
    -- value_precise_raw: Wei as numeric string (matches Ethereum's format)
    coalesce(rt.value_wei::varchar, '0') as value_precise_raw,
    -- value_precise: Native token units as numeric string (human-readable).
    -- Use NUMBER(38,18) division to avoid FLOAT round-trip precision loss.
    coalesce((rt.value_wei::decimal(38,0) / pow(10, 18))::decimal(38,18)::varchar, '0') as value_precise,
    -- Transaction fee: gas_used * effective_gas_price (in Wei), converted to native token
    -- In Dune, gas_price IS the effective gas price (actual price paid per gas unit).
    -- For legacy txs: sender's bid. For EIP-1559: min(base_fee + priority_fee, max_fee_per_gas).
    (rt.gas_used * rt.gas_price / 1e18)::float as tx_fee,
    (rt.gas_used * rt.gas_price)::varchar(16777216) as tx_fee_precise,
    rt.success::boolean as tx_succeeded,
    -- tx_type: Normalize Dune's string-typed `type` field to EIP-2718 numeric envelope IDs.
    --
    -- Why this CASE exists:
    --   Dune's `type` column arrives as VARCHAR, not a number. It may contain:
    --   (a) Klaytn-native long names: 'TxTypeLegacyTransaction', 'TxTypeEthereumAccessList', etc.
    --       These are Katana/Klaytn-specific and only appear on this chain.
    --   (b) Standard short-form names: 'Legacy', 'AccessList', 'DynamicFee', 'Blob'
    --       Added defensively — if Dune ever normalizes Katana types to match other chains.
    --   (c) Numeric strings: '0', '1', '2', '3' — handled by the try_cast fallback.
    --
    -- EIP-2718 type IDs: 0=Legacy, 1=AccessList (EIP-2930), 2=DynamicFee (EIP-1559), 3=Blob (EIP-4844)
    -- The Bronze universal schema requires tx_type as number(38,0) for cross-provider UNION ALL.
    case
        when rt.type = 'TxTypeLegacyTransaction' or rt.type = 'Legacy' then 0
        when rt.type = 'TxTypeEthereumAccessList' or rt.type = 'AccessList' then 1
        when rt.type = 'TxTypeEthereumDynamicFee' or rt.type = 'DynamicFee' then 2
        when rt.type = 'Blob' then 3
        else try_cast(rt.type as number)  -- handles numeric strings ('0', '1', etc.)
    end::number(38,0) as tx_type,
    rt.nonce::number(38,0) as nonce,
    rt.index::number(38,0) as transaction_index,
    rt.data_hex::varchar(16777216) as input_data,
    rt.gas_price::float as gas_price,
    -- In Dune, gas_price already IS the effective gas price (see tx_fee comment above)
    rt.gas_price::float as effective_gas_price,
    rt.gas_used::number(38,0) as gas_used,
    rt.gas_limit::number(38,0) as gas_limit,
    sum(rt.gas_used) over (
        partition by rt.block_number
        order by rt.index
        rows between unbounded preceding and current row
    )::number(38,0) as cumulative_gas_used,
    rt.max_fee_per_gas::float as max_fee_per_gas,
    rt.max_priority_fee_per_gas::float as max_priority_fee_per_gas,
    -- Access list (real data from Dune)
    rt.access_list::variant as access_list,
    -- Source unique ID
    rt.hash_hex::varchar(16777216) as source_unique_id,
    -- Chain-specific metadata organized by domain:
    -- l1_settlement_data:  OP-Stack L1 fee components (Katana settles to Ethereum L1)
    -- l1_batch_data:       ZK-stack L1 batch coordinates (Katana is Agglayer/ZK-Stack)
    -- chain_specific_fees: Standard EIP-1559 priority + Isthmus-style operator fee scalars
    object_construct_keep_null(
        'l1_settlement_data', object_construct_keep_null(
            'l1_fee', rt.l1_fee,
            'l1_gas_used', rt.l1_gas_used,
            'l1_gas_price', rt.l1_gas_price,
            'l1_fee_scalar', rt.l1_fee_scalar,
            'l1_block_number', rt.l1_block_number,
            'l1_timestamp', rt.l1_timestamp,
            'l1_tx_origin', lower(rt.l1_tx_origin_hex)
        ),
        'l1_batch_data', object_construct_keep_null(
            'l1_batch_number', rt.l1_batch_number,
            'l1_batch_tx_index', rt.l1_batch_tx_index
        ),
        'chain_specific_fees', object_construct_keep_null(
            'priority_fee_per_gas', rt.priority_fee_per_gas,
            'operator_fee_constant', rt.operator_fee_constant,
            'operator_fee_scalar', rt.operator_fee_scalar
        ),
        'authorization_list', rt.authorization_list  -- EIP-7702 set-code authorizations (variant array)
    ) as additional_chain_metadata,
    -- Chain metadata from dimension table (source of truth)
    c.artemis_chain_id,
    c.chain,
    c.vm_type,
    'dune' as source_system,
    current_timestamp::timestamp_ntz as ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    -- Row hash for incremental efficiency (exclude metadata columns and unique key)
    --
    -- EXCLUDED (immutable blockchain data - never changes once transaction is confirmed):
    --   - block_number, block_timestamp, block_date (immutable)
    --   - transaction_hash (unique key)
    --   - transaction_index (immutable - position in block)
    --   - tx_succeeded (immutable - transaction success status)
    --   - nonce (immutable - once transaction is confirmed, nonce is fixed)
    --   - tx_type (immutable - transaction type doesn't change once confirmed)
    --   - origin_function_signature (immutable - derived from input data)
    --
    -- EXCLUDED (metadata/tracking/computed columns):
    --   - ingested_at, updated_at, source_system, source_row_hash
    --   - value, value_precise (computed/derived from value_precise_raw)
    --   - cumulative_gas_used (computed from gas_used using window function)
    --
    -- INCLUDED (mutable/correctable content fields):
    --   - from_address, to_address (transaction addresses - could be corrected if misidentified)
    --   - value_binary (source of truth for value - could be corrected)
    --   - input_data (transaction input data - could be corrected if misidentified)
    --   - gas_used, gas_limit (gas calculations - could be corrected)
    --   - tx_fee, tx_fee_precise (fee calculations - could be corrected)
    --   - gas_price, effective_gas_price (gas pricing - could be corrected)
    --   - max_fee_per_gas, max_priority_fee_per_gas (EIP-1559 fee parameters - could be corrected)
    --   - access_list (EIP-2930 data - could be corrected)
    --   - l1_fee, l1_gas_used, l1_gas_price, l1_fee_scalar (OP-Stack L1 settlement - could be corrected)
    --   - l1_batch_number, l1_batch_tx_index (ZK-stack batch coords - could be corrected)
    --   - priority_fee_per_gas, operator_fee_constant, operator_fee_scalar (chain-specific fees)
    --   - authorization_list (EIP-7702 - could be corrected)
    --
    -- Best Practice: Hash only fields that CAN change and represent actual transaction content.
    -- Immutable fields add noise without value since they never change for a given transaction_hash.
    -- NOTE: Uses normalize_numeric_for_hash for FLOAT columns to prevent spurious hash changes
    -- from floating-point precision issues. See: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md
    md5(concat_ws('|',
        coalesce(lower(rt.from_hex), ''),
        coalesce(lower(rt.to_hex), ''),
        coalesce(rt.value_binary::varchar, ''),
        coalesce(rt.data_hex, ''),
        coalesce(rt.gas_used::varchar, ''),
        coalesce(rt.gas_limit::varchar, ''),
        {{ normalize_numeric_for_hash('rt.gas_used * rt.gas_price / 1e18', precision=18) }},
        {{ normalize_numeric_for_hash('rt.gas_used * rt.gas_price', precision=0) }},
        {{ normalize_numeric_for_hash('rt.gas_price', precision=0) }},  -- gas_price (also feeds effective_gas_price column — Dune treats them as equal)
        {{ normalize_numeric_for_hash('rt.max_fee_per_gas', precision=0) }},
        {{ normalize_numeric_for_hash('rt.max_priority_fee_per_gas', precision=0) }},
        coalesce(rt.access_list::varchar, ''),
        coalesce(rt.priority_fee_per_gas::varchar, ''),
        coalesce(rt.l1_fee::varchar, ''),
        coalesce(rt.l1_gas_used::varchar, ''),
        coalesce(rt.l1_gas_price::varchar, ''),
        coalesce(rt.l1_batch_number::varchar, ''),
        coalesce(rt.l1_batch_tx_index::varchar, ''),
        coalesce(rt.operator_fee_constant::varchar, ''),
        coalesce(rt.operator_fee_scalar::varchar, ''),
        coalesce(rt.authorization_list::varchar, '')
    )) as source_row_hash
from converted_values rt  -- aliased 'rt' to keep all existing column references unchanged
cross join chain_assignment c
