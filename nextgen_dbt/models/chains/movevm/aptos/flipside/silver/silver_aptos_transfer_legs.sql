{{ config(
    enabled=false,
    group="aptos"
) }}

-- ============================================================================
-- DEPRECATED: Silver layer is pass-through for Aptos transfers
-- ============================================================================
-- Gold reads directly from Bronze (leg-level). Pairing of WithdrawEvent /
-- DepositEvent legs into one-row-per-transfer happens at core/movevm/ in
-- fact_movevm_token_transfers, which calls
-- build_movevm_leg_pair_reconstruction() against fact_movevm_transfer_legs.
-- The pairing logic is shared across MoveVM chains (Aptos + Sui).
-- ============================================================================

select null as deprecated
