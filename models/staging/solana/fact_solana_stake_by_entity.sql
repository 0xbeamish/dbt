{{
    config(
        materialized="incremental",
        unique_key=["date", "entity"],
        snowflake_warehouse="SOLANA",
    )
}}

with validator_epochs as (
    select
        to_date(epoch_start_timestamp) as date
        , coalesce(validator_name, 'Unknown') as entity
        , vote_pubkey
        , active_stake_sol
        , epoch
    from {{ source('SOLANA_FLIPSIDE_GOV', 'ez_validator_epoch_metrics') }}
    where active_stake_sol > 0
    {% if is_incremental() %}
        and to_date(epoch_start_timestamp) >= (select max(date) - 3 from {{ this }})
    {% endif %}
),

-- Each epoch spans ~2-3 days and maps to a single date via epoch_start_timestamp.
-- Multiple validators can share the same entity name (especially 'Unknown'),
-- so we aggregate all validators per entity per date.
-- When multiple epochs land on the same date, take only the latest epoch per validator.
latest_epoch_per_date as (
    select
        date
        , entity
        , active_stake_sol
    from validator_epochs
    qualify row_number() over (
        partition by date, vote_pubkey
        order by epoch desc
    ) = 1
)

select
    date
    , entity
    , sum(active_stake_sol) as total_staked_sol
from latest_epoch_per_date
group by date, entity
