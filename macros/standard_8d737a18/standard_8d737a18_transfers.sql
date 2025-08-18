{% macro standard_8d737a18_transfers(chain) %}
with
    token_transfers_with_fees as (
        select
            block_timestamp as transaction_timestamp,
            DATE(block_timestamp) as date_day,
            block_number,
            transaction_index as transfer_index,
            event_index,
            transaction_hash,
            from_address as sender_address,
            to_address as receiver_address,
            contract_address,
            amount_raw,
            amount_native,
            amount as amount_usd,
            price,
            case 
                when substr(ca.chain_agnostic_id, 0, 7) = 'eip155:' then lower(ca.chain_agnostic_id || ':' || replace(replace(contract_address, '0x', ''), '0:', '')) 
                else ca.chain_agnostic_id || ':' || replace(replace(contract_address, '0x', ''), '0:', '') 
            end as asset_id,
            '{{chain}}' as chain_name,
            ca.chain_agnostic_id as chain_id
        from {{ ref('fact_' ~ chain ~ '_transfers') }} st
        left join {{ ref("chain_agnostic_ids") }} ca
            on '{{chain}}' = ca.chain
        {% if is_incremental() %} 
            where block_timestamp >= (
                select dateadd('day', -3, max(transaction_timestamp))
                from {{ this }}
            )
        {% endif %}
    )

select 
    token_transfers_with_fees.transaction_timestamp,
    token_transfers_with_fees.date_day,
    token_transfers_with_fees.block_number,
    token_transfers_with_fees.transfer_index,
    token_transfers_with_fees.event_index,
    token_transfers_with_fees.transaction_hash,
    token_transfers_with_fees.contract_address,
    token_transfers_with_fees.sender_address,
    token_transfers_with_fees.receiver_address,
    token_transfers_with_fees.amount_raw,
    token_transfers_with_fees.amount_native,
    token_transfers_with_fees.amount_usd,
    token_transfers_with_fees.price,
    token_transfers_with_fees.asset_id,
    token_transfers_with_fees.chain_name,
    token_transfers_with_fees.chain_id
from token_transfers_with_fees

{% endmacro %}