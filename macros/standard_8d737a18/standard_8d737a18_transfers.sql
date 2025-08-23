{% macro standard_8d737a18_transfers(chain) %}
with
    transfers as (
        select
            block_timestamp as transaction_timestamp,
            DATE(block_timestamp) as date_day,
            block_number,
            transaction_hash,
            transaction_index as transaction_position,
            {% if chain == 'aptos' %}
                event_index as transfer_index,
            {% else %}
                event_index as transfer_index,
                trace_index,
            {% endif %}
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
    transfers.transaction_timestamp,
    transfers.date_day,
    transfers.block_number,
    transfers.transaction_hash,
    transfers.transaction_position,
    {% if chain == 'aptos' %}
        transfers.transfer_index,
    {% else %}
        transfers.transfer_index,
        transfers.trace_index,
    {% endif %}
    transfers.contract_address,
    transfers.sender_address,
    transfers.receiver_address,
    transfers.amount_raw as raw_amount_asset,
    transfers.amount_native as amount_asset,
    transfers.amount_usd as usd_amount_asset,
    transfers.price,
    transfers.asset_id,
    transfers.chain_name,
    transfers.chain_id
from transfers

{% endmacro %}