{{config(materialized="incremental", unique_key='account_address', snowflake_warehouse="SQUADS")}}

{#
    DO NOT --full-refresh this model without restoring from backup afterward.

    The SMRTz (Drift Safe) branch uses a lateral flatten on fact_events inner
    instructions, filtering for createAccount events where owner = SMRTz.
    Flipside changed how they decode the owner field around Feb 2026 — inner
    instructions now attribute owner to the actual system program (e.g. WrgN...,
    TokenkegQ...) instead of the parent SMRTz program. This means a full refresh
    re-scan of the source yields zero matches for ~21,500 historical Drift Safe
    accounts that were captured incrementally before the schema change.

    On 2026-02-19 these addresses were restored from:
        ADMIN_BACKUPS.PC_DBT_DB__PROD__2026_02_18.FACT_SQUADS_NEW_ACCOUNTS

    The QUALIFY clause below deduplicates rows within each incremental batch.
    The lateral flatten can produce multiple createAccount events for the same
    newAccount address in a single transaction, and the first_value() window
    function collapses values but not rows. QUALIFY ensures exactly one row per
    account_address.
#}

with
new_accounts as (
    select block_timestamp, tx_id as transaction_hash, program_id, value:parsed:info:newAccount::string as account_address
    from {{ source('SOLANA_FLIPSIDE', 'fact_events') }},
    lateral flatten(input => inner_instruction:instructions)
    where program_id = 'SMRTzfY6DfH5ik3TKiyLFfXexV8uSG3d2UksSCYdunG'
        and value:parsed:type::string = 'createAccount'
        and value:parsed:info:owner::string = 'SMRTzfY6DfH5ik3TKiyLFfXexV8uSG3d2UksSCYdunG'
    {% if is_incremental() %}
        and block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}

    union all

    select block_timestamp, tx_id as transaction_hash, program_id, value:pubkey::string as account_address
    from {{ source('SOLANA_FLIPSIDE', 'fact_decoded_instructions') }},
    lateral flatten(input => decoded_instruction:accounts)
    where program_id = 'SMPLecH534NA9acpos4G6x7uf3LWbCAwZQE9e8ZekMu'
        and event_type in ('create')
        and value:name::string = 'multisig'
    {% if is_incremental() %}
        and block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}

    union all

    select block_timestamp, tx_id as transaction_hash, program_id, value:pubkey::string as account_address
    from {{ source('SOLANA_FLIPSIDE', 'fact_decoded_instructions') }},
    lateral flatten(input => decoded_instruction:accounts)
    where program_id = 'SQDS4ep65T869zMMBKyuUq6aD6EgTu8psMjkvj52pCf'
        and event_type in ('multisigCreateV2', 'multisigCreate')
        and value:name::string = 'multisig'
    {% if is_incremental() %}
        and block_timestamp > (select max(block_timestamp) from {{ this }})
    {% endif %}
)

select
    first_value(block_timestamp) over (partition by account_address order by block_timestamp) as block_timestamp,
    first_value(transaction_hash) over (partition by account_address order by block_timestamp) as transaction_hash,
    first_value(program_id) over (partition by account_address order by block_timestamp) as program_id,
    account_address
from new_accounts
{% if is_incremental() %}
    where account_address not in (select account_address from {{ this }})
    qualify row_number() over (partition by account_address order by block_timestamp) = 1
{% endif %}
