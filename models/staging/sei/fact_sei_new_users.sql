{{ config(
    materialized="incremental",
    unique_key=["from_address"],
    incremental_strategy="merge",
    snowflake_warehouse="SEI_LG"
) }}

with
    -- Get addresses from the lookback window (3 days from max date in table)
    recent_transactions as (
        select
            from_address,
            raw_date
        from {{ ref('fact_sei_evm_transactions_v2') }}
        where raw_date < to_date(sysdate())
        {% if is_incremental() %}
            and raw_date::date >= (
                select dateadd('day', -3, max(first_seen_date))
                from {{ this }}
            )
        {% endif %}
    ),
    -- Find first appearance date for each address in the window
    address_first_seen as (
        select
            from_address,
            min(raw_date::date) as first_seen_date
        from recent_transactions
        where from_address is not null
        group by from_address
    )
select
    address_first_seen.from_address,
    address_first_seen.first_seen_date
from address_first_seen

