{% set lookback_days = get_lookback_days() %}

{{ config(
    alias="fact_events",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    merge_exclude_columns=["transaction_hash", "event_index", "ingested_at"],
    cluster_by=["block_date"],
    snowflake_warehouse='NEXT_GEN_XL',
    pre_hook=[dynamic_warehouse_prehook('NEXT_GEN_XL', 'NEXT_GEN_XL')],
    database="SILVER",
    schema="OPTIMISM"
) }}

-- Silver layer: ACTIVE for Optimism events (exception to optimization pattern)
-- Reason: Unions bronze_optimism_events with 4 genesis stablecoin transfer sources
--
-- Genesis token transfers represent pre-existing stablecoin balances at mainnet launch (2021-11-11)
-- ~178,916 synthetic Transfer events for DAI, USDC.e, USDT, sUSD
-- Only included on full refresh - skip on incremental runs for efficiency
--
-- KEY FEATURE: override_decoded_log
-- Genesis events have pre-computed decoded Transfer structures.
-- Downstream decoded_events uses IFF to bypass UDF when override_decoded_log is present.


with bronze_events as (
    select * from {{ ref("bronze_optimism_events") }}
    where {{ build_date_cte_filter(
        date_column='block_date',
        lookback_days=lookback_days
    ) }}
),

{% if not is_incremental() %}
-- Genesis stablecoin balances - only on full refresh
bronze_genesis_dai as (
    select * from {{ ref("bronze_optimism_genesis_dai_transfers") }}
),

bronze_genesis_usdce as (
    select * from {{ ref("bronze_optimism_genesis_usdce_transfers") }}
),

bronze_genesis_usdt as (
    select * from {{ ref("bronze_optimism_genesis_usdt_transfers") }}
),

bronze_genesis_susd as (
    select * from {{ ref("bronze_optimism_genesis_susd_transfers") }}
),
{% endif %}

unified_events as (
    select * from bronze_events
    {% if not is_incremental() %}
    union all
    select * from bronze_genesis_dai
    union all
    select * from bronze_genesis_usdce
    union all
    select * from bronze_genesis_usdt
    union all
    select * from bronze_genesis_susd
    {% endif %}
)

select
    block_number,
    block_timestamp,
    block_date,
    transaction_hash,
    transaction_index,
    event_index,
    contract_address,
    topics,
    topic_0,
    topic_1,
    topic_2,
    topic_3,
    data,
    event_removed,
    tx_from_address,
    tx_to_address,
    origin_function_signature,
    tx_succeeded,
    fact_event_logs_id,
    topic_data,
    artemis_chain_id,
    chain,
    vm_type,
    has_override,
    override_event_type,
    override_decoded_log,
    source_system,
    ingested_at,
    current_timestamp::timestamp_ntz as updated_at,
    source_row_hash
from unified_events
where {{ build_hash_based_filter(['transaction_hash', 'event_index'], hash_column='source_row_hash', lookback_days=lookback_days) }}
