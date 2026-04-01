{% macro classify_labeled_transfer_type(from_prefix='fl', to_prefix='tl') %}
{#
    Derives labeled_transfer_type from address label columns.
    Shared between vw_evm_token_transfers_labeled and vw_evm_token_transfers_asof.

    Parameters:
        from_prefix: table alias for FROM address labels (default: 'fl')
        to_prefix: table alias for TO address labels (default: 'tl')

    Expects upstream columns: t.is_mint, t.is_burn
    Expects label columns: artemis_category_id, is_wallet (on both from/to aliases)
#}
case
    when t.is_mint then 'mint'
    when t.is_burn then 'burn'
    -- CEX interactions
    when coalesce({{ from_prefix }}.is_wallet, true) and coalesce({{ to_prefix }}.artemis_category_id, '') = 'cex'
        then 'cex_deposit'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'cex' and coalesce({{ to_prefix }}.is_wallet, true)
        then 'cex_withdrawal'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'cex' and coalesce({{ to_prefix }}.artemis_category_id, '') = 'cex'
        then 'cex_internal'
    -- Bridge movements
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'bridge' or coalesce({{ to_prefix }}.artemis_category_id, '') = 'bridge'
        then 'bridge_transfer'
    -- DeFi interactions
    when coalesce({{ from_prefix }}.is_wallet, true) and coalesce({{ to_prefix }}.artemis_category_id, '') = 'defi'
        then 'defi_deposit'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'defi' and coalesce({{ to_prefix }}.is_wallet, true)
        then 'defi_withdrawal'
    when coalesce({{ from_prefix }}.artemis_category_id, '') = 'defi' and coalesce({{ to_prefix }}.artemis_category_id, '') = 'defi'
        then 'defi_internal'
    -- P2P (wallet to wallet)
    when coalesce({{ from_prefix }}.is_wallet, true) and coalesce({{ to_prefix }}.is_wallet, true)
        then 'p2p'
    -- Contract to contract
    when not coalesce({{ from_prefix }}.is_wallet, true) and not coalesce({{ to_prefix }}.is_wallet, true)
        then 'contract_to_contract'
    -- Mixed
    when coalesce({{ from_prefix }}.is_wallet, true) and not coalesce({{ to_prefix }}.is_wallet, true)
        then 'wallet_to_contract'
    when not coalesce({{ from_prefix }}.is_wallet, true) and coalesce({{ to_prefix }}.is_wallet, true)
        then 'contract_to_wallet'
    else 'uncategorized'
end
{% endmacro %}
