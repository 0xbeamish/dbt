{% macro classify_labeled_transfer_type(
    from_prefix='fl', to_prefix='tl',
    is_from_wallet_expr=none, is_to_wallet_expr=none,
    is_mint_expr=none, is_burn_expr=none
) %}
{#
    Derives labeled_transfer_type from address label columns.
    Shared between vw_evm_token_transfers_labeled, vw_evm_native_transfers_labeled,
    and vw_evm_token_transfers_asof.

    Parameters:
        from_prefix: table alias for FROM address labels (default: 'fl')
        to_prefix: table alias for TO address labels (default: 'tl')
        is_from_wallet_expr: SQL expression for from-address wallet detection
            (default: '{from_prefix}.is_wallet')
        is_to_wallet_expr: SQL expression for to-address wallet detection
            (default: '{to_prefix}.is_wallet')
        is_mint_expr: SQL expression for mint detection (default: 't.is_mint')
        is_burn_expr: SQL expression for burn detection (default: 't.is_burn')

    Expects label columns: artemis_category_id (on both from/to aliases)
#}
{% set from_wallet = is_from_wallet_expr or (from_prefix ~ '.is_wallet') %}
{% set to_wallet = is_to_wallet_expr or (to_prefix ~ '.is_wallet') %}
{% set mint_check = is_mint_expr or 't.is_mint' %}
{% set burn_check = is_burn_expr or 't.is_burn' %}
case
    when {{ mint_check }} then 'mint'
    when {{ burn_check }} then 'burn'
    -- CEX interactions
    when coalesce({{ from_wallet }}, true) and coalesce({{ to_prefix }}.artemis_category_id, '') = 'cex'
        then 'cex_deposit'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'cex' and coalesce({{ to_wallet }}, true)
        then 'cex_withdrawal'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'cex' and coalesce({{ to_prefix }}.artemis_category_id, '') = 'cex'
        then 'cex_internal'
    -- Bridge movements
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'bridge' or coalesce({{ to_prefix }}.artemis_category_id, '') = 'bridge'
        then 'bridge_transfer'
    -- DeFi interactions
    when coalesce({{ from_wallet }}, true) and coalesce({{ to_prefix }}.artemis_category_id, '') = 'defi'
        then 'defi_deposit'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'defi' and coalesce({{ to_wallet }}, true)
        then 'defi_withdrawal'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'defi' and coalesce({{ to_prefix }}.artemis_category_id, '') = 'defi'
        then 'defi_internal'
    -- P2P (wallet to wallet)
    when coalesce({{ from_wallet }}, true) and coalesce({{ to_wallet }}, true)
        then 'p2p'
    -- Contract to contract
    when not coalesce({{ from_wallet }}, true) and not coalesce({{ to_wallet }}, true)
        then 'contract_to_contract'
    -- Mixed
    when coalesce({{ from_wallet }}, true) and not coalesce({{ to_wallet }}, true)
        then 'wallet_to_contract'
    when not coalesce({{ from_wallet }}, true) and coalesce({{ to_wallet }}, true)
        then 'contract_to_wallet'
    else 'uncategorized'
end
{% endmacro %}
