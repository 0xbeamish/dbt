{{config(materialized="table", snowflake_warehouse="SQUADS")}}

-- Maps Drift subaccount PDAs (user) to wallet addresses (user_authority).
--
-- Drift supports up to N concurrent subaccounts per wallet. Each subaccount:
--   - Has its own PDA (the "user" column)
--   - Holds independent deposits, margins, and positions
--   - Is isolated from other subaccounts (no cross-subaccount liquidation)
-- See: https://docs.drift.trade/getting-started/managing-subaccount
--
-- Grain: one row per subaccount (user). user_authority is NOT unique — a single
-- wallet can map to multiple subaccounts. Downstream, fact_squads_balances_drift_api
-- joins on user to resolve each subaccount's balance, then
-- fact_squads_forward_filled_usdc_drift_deposits SUMs by user_authority.
--
-- This mapping is also consumed by the Modal extract (extract_squads) to pull
-- Drift API balance snapshots.
select distinct user, user_authority
from {{ ref('fact_squads_usdc_drift_DepositRecord') }}
where user is not null
