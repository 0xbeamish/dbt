-- This table tracks the first transaction date for each address on SEI.
-- It identifies new users by finding the earliest transaction date per address
-- from the upstream fact_sei_evm_transactions_v2 table.

-- This table was created because the new users CTE in the original get_fundamental_data_for_chain 
--macro was taking too long to compute.
--
-- IMPORTANT: If fact_sei_evm_transactions_v2 is full refreshed, this table
-- must also be full refreshed to ensure data consistency, as historical
-- transaction dates may change and affect first_seen_date calculations.

{{ config(
    materialized="incremental",
    unique_key=["from_address"],
    incremental_strategy="merge",
    snowflake_warehouse="SEI_LG"
) }}

with source_transactions as (
    select
        from_address,
        raw_date::date as transaction_date
    from {{ ref('fact_sei_evm_transactions_v2') }}
    where from_address is not null
        {% if is_incremental() %}
            and raw_date::date >= (select dateadd('day', -3, max(first_seen_date)) from {{ this }})
        {% endif %}
),

address_first_seen as (
    select
        from_address,
        min(transaction_date) as first_seen_date
    from source_transactions
    group by from_address
)

select
    from_address,
    first_seen_date
from address_first_seen
{% if is_incremental() %}
    -- Only process addresses not already in table
    where not exists (
        select 1
        from {{ this }} existing
        where existing.from_address = address_first_seen.from_address
    )
{% endif %}