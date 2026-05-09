{% macro build_movevm_leg_pair_reconstruction(leg_relation, lookback_days=none) %}
    {#-
        VM-LEVEL LEG-PAIR RECONSTRUCTION FOR MOVEVM TOKEN TRANSFERS

        Move's coin / fungible-asset modules emit transfers as TWO events:
          - WithdrawEvent on the sender's account
          - DepositEvent on the receiver's account
        This macro pairs the legs back into one row per transfer (with
        unmatched legs classified as mint/burn). It consumes a leg-level
        relation (e.g. ref('fact_movevm_transfer_legs')) and is reused by
        both Aptos and Sui (and future MoveVM chains) — Sui's leg feed
        adopts the same column shape, so no chain-specific pairing logic
        is needed.

        Required input columns on `leg_relation` (one row per leg):
          - block_number, block_timestamp, block_date
          - transaction_hash, transaction_index, event_index
          - leg_id (surrogate)
          - transfer_event ('WithdrawEvent' | 'DepositEvent')
          - account_address, token_address, store_address
          - amount_raw, amount, token_decimals, token_symbol, token_name
          - is_fungible, tx_succeeded, module_type
          - additional_chain_metadata (VARIANT, with key 'creation_number')
          - artemis_chain_id, chain, vm_type, source_system, ingested_at

        TODO(sui): The vocabulary here leaks Aptos-specific names —
        transfer_event ∈ {WithdrawEvent, DepositEvent}, module_type ∈
        {coin, fungible_asset}, and store_address are all Aptos terms. When
        Sui joins the MoveVM family, generalize these to MoveVM-neutral
        names (e.g., transfer_event ∈ {DEBIT, CREDIT}, module_type ∈
        {fungible_v1, fungible_v2}, holder_object_address). Deferred until
        Sui lands so we don't churn the only consumer.

        Output cardinality (per (chain, block_date) partition):
          - one row per paired transfer (transfer_category='transfer')
          - one row per lone DepositEvent (transfer_category='mint')
          - one row per lone WithdrawEvent (transfer_category='burn')

        EDGE CASE — same-token same-amount batched legs: when a tx emits N
        Withdraw + N Deposit legs of the same (token_address, amount_raw)
        (e.g. a DEX routing 100 USDC through multiple hops), the side_rn
        ROW_NUMBER() pairs them deterministically by (event_index,
        account_address). The pairing is stable across runs but may not
        reflect the actual on-chain transfer graph — from_address/to_address
        per row is one valid permutation, not the only one. Aggregate volumes
        and balances are unaffected; only per-transfer source/sink attribution
        is approximate. Same trade-off EVM makes implicitly when a tx contains
        multiple Transfer events of the same (contract, value).

        Args:
            leg_relation: ref()/source()/relation expression for the leg fact.
            lookback_days: Number of days to look back. Defaults to
                get_lookback_days() so the caller can stay terse.

        Usage (in core/movevm/fact_movevm_token_transfers.sql):
            {{ build_movevm_leg_pair_reconstruction(ref('fact_movevm_transfer_legs')) }}

        Related:
            macros/config/movevm_chains_config.sql ('transfer_legs' fact type)
            macros/movevm/build_movevm_union_all_sql.sql (the leg-fact unioner)
    -#}
    {% set actual_lookback_days = lookback_days if lookback_days is not none else get_lookback_days() %}

with bronze_legs as (
    select * from {{ leg_relation }}
    where {{ build_date_cte_filter(date_column='block_date', lookback_days=actual_lookback_days) }}
),

{# Deterministic within-tx ordering: for each (tx_hash, token_address, amount_raw, side)
   group, number the rows by (event_index, account_address, store_address). Side 1 = withdraw,
   side 2 = deposit. This lets us match withdraw_rn=1 to deposit_rn=1 across sides.

   Tiebreaker rationale: (event_index, account_address) alone is not unique when the same
   (tx, token, amount) emits multiple legs sharing event_index across coin/fungible_asset
   module variants — adding store_address breaks that tie deterministically (each leg has
   a distinct holder store on FA; on coin, store_address falls back to account_address and
   the pair is naturally unique). #}
ranked_legs as (
    select
        bl.*,
        row_number() over (
            partition by bl.transaction_hash, bl.token_address, bl.amount_raw, bl.transfer_event
            order by bl.event_index, bl.account_address, bl.store_address
        ) as side_rn
    from bronze_legs bl
),

withdraws as (
    select * from ranked_legs where transfer_event = 'WithdrawEvent'
),

deposits as (
    select * from ranked_legs where transfer_event = 'DepositEvent'
),

{# Full outer join pairs legs within (tx_hash, token_address, amount_raw, side_rn) —
   a leg missing on one side means it's a mint or burn. #}
paired as (
    select
        coalesce(w.block_number, d.block_number) as block_number,
        coalesce(w.block_timestamp, d.block_timestamp) as block_timestamp,
        coalesce(w.block_date, d.block_date) as block_date,
        coalesce(w.transaction_hash, d.transaction_hash) as transaction_hash,
        coalesce(w.transaction_index, d.transaction_index) as transaction_index,

        {# Canonical event_index for the reconstructed transfer. Aptos guarantees event_index
           is unique within a transaction across ALL events (withdraws, deposits, others).
           So picking ONE side's event_index per output row guarantees uniqueness across
           rows within a tx, given the side_rn pairing is 1:1.

           - paired: withdraw leg's event_index (Move emits Withdraw before Deposit;
             both are unique within tx so either is fine, but withdraw is canonical).
           - mint-only: deposit leg's event_index
           - burn-only: withdraw leg's event_index

           Why NOT least(w.event_index, d.event_index): least() can collide across rows
           when paired with FA module's multiple-legs-per-token shape. Using a single-side
           event_index inherits the source's uniqueness guarantee. #}
        coalesce(w.event_index, d.event_index) as event_index,

        w.account_address as from_address,
        d.account_address as to_address,
        coalesce(w.token_address, d.token_address) as token_address,
        coalesce(w.store_address, d.store_address) as store_address,

        coalesce(w.amount_raw, d.amount_raw) as amount_raw,
        coalesce(w.amount, d.amount) as amount,
        coalesce(w.token_decimals, d.token_decimals) as token_decimals,
        coalesce(w.token_symbol, d.token_symbol) as token_symbol,
        coalesce(w.token_name, d.token_name) as token_name,
        coalesce(w.is_fungible, d.is_fungible) as is_fungible,
        coalesce(w.tx_succeeded, d.tx_succeeded) as tx_succeeded,
        coalesce(w.module_type, d.module_type) as module_type,

        case
            when w.leg_id is not null and d.leg_id is not null then 'transfer'
            when w.leg_id is null and d.leg_id is not null then 'mint'
            when w.leg_id is not null and d.leg_id is null then 'burn'
        end as transfer_category,

        {# additional_chain_metadata merges both leg surrogates so downstream can backtrack to source #}
        object_construct(
            'withdraw_leg_id', w.leg_id,
            'deposit_leg_id', d.leg_id,
            'withdraw_event_index', w.event_index,
            'deposit_event_index', d.event_index,
            'withdraw_creation_number', w.additional_chain_metadata:creation_number,
            'deposit_creation_number', d.additional_chain_metadata:creation_number,
            'token_decimals_resolved', coalesce(w.token_decimals, d.token_decimals)
        )::variant as additional_chain_metadata,

        coalesce(w.artemis_chain_id, d.artemis_chain_id) as artemis_chain_id,
        coalesce(w.chain, d.chain) as chain,
        coalesce(w.vm_type, d.vm_type) as vm_type,
        coalesce(w.source_system, d.source_system) as source_system,
        coalesce(w.ingested_at, d.ingested_at) as ingested_at,

        md5(
            coalesce(w.leg_id, '') || '|' ||
            coalesce(d.leg_id, '') || '|' ||
            coalesce(coalesce(w.transaction_hash, d.transaction_hash), '') || '|' ||
            coalesce(coalesce(w.token_address, d.token_address), '') || '|' ||
            coalesce(coalesce(w.amount_raw, d.amount_raw)::varchar, '') || '|' ||
            coalesce(w.account_address, '') || '|' ||
            coalesce(d.account_address, '')
        )::varchar as source_row_hash

    from withdraws w
    full outer join deposits d
        on w.transaction_hash = d.transaction_hash
        and w.token_address = d.token_address
        and w.amount_raw = d.amount_raw
        and w.side_rn = d.side_rn
)

select * from paired
{% endmacro %}
