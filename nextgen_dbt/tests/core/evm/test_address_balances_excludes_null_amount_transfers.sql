{#
    Regression guard for #4528: any balance row for a (chain, date, contract, address)
    position where every transfer had NULL amount_raw means the NULL filter in
    source_transfers CTE was removed or bypassed. UNION deduplicates positions that
    appear on both the to_address and from_address sides before the join.
#}

{{ config(
    snowflake_warehouse='NEXTGEN_EVM_LARGE',
    severity='warn',
    tags=['evm_core']
) }}

with null_only_positions as (
    select
        artemis_chain_id,
        block_date,
        contract_address,
        to_address as address
    from {{ ref('fact_evm_token_transfers') }}
    where block_date >= current_date - 3
        and block_date < current_date
        and to_address != '0x0000000000000000000000000000000000000000'
    group by 1, 2, 3, 4
    having count_if(amount_raw is null) = count(*)

    union

    select
        artemis_chain_id,
        block_date,
        contract_address,
        from_address as address
    from {{ ref('fact_evm_token_transfers') }}
    where block_date >= current_date - 3
        and block_date < current_date
        and from_address != '0x0000000000000000000000000000000000000000'
    group by 1, 2, 3, 4
    having count_if(amount_raw is null) = count(*)
)

select
    ab.artemis_chain_id,
    ab.chain,
    ab.block_date,
    ab.address,
    ab.contract_address,
    ab.daily_net_flow_raw,
    ab.transfer_count
from {{ ref('fact_evm_address_balances') }} ab
inner join null_only_positions nop
    on ab.artemis_chain_id = nop.artemis_chain_id
    and ab.block_date = nop.block_date
    and ab.contract_address = nop.contract_address
    and ab.address = nop.address
limit 100
