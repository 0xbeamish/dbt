{{
    config(
        materialized="table",
        snowflake_warehouse="MAKER",
        database="maker",
        schema="raw",
        alias="fact_maker_sky_token_incentives"
    )
}}
-- Sky token incentives, tracks reward claims from staking rewards contracts
-- Sky uses a rotating set of StakingRewards contracts so we need to join on the event index to get the correct SKY token transfer
with reward_paid as (
    SELECT 
        block_timestamp,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address
    FROM 
    {{ ref("fact_ethereum_decoded_events") }}
    WHERE TRUE
    -- AND contract_address = lower('0xb44c2fb4181d7cb06bdff34a46fdfe4a259b40fc')
    AND event_name = 'RewardPaid'
)
SELECT
    t.block_timestamp::date as date
    , r.contract_address as staking_rewards_contract
    , sum(t.amount) as token_incentives
    , sum(t.amount_native) as token_incentives_native
FROM
    {{ ref("fact_ethereum_token_transfers") }} t
JOIN reward_paid r ON (
    t.transaction_hash = r.transaction_hash
    AND t.event_index = r.event_index - 1 -- SKY token transfer is always the event before RewardPaid
)
WHERE t.contract_address = lower('0x56072c95faa701256059aa122697b133aded9279') -- SKY token
GROUP BY 1, 2