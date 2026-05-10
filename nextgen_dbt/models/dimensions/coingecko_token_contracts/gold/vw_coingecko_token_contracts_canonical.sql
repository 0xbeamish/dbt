{{ config(
    alias="vw_coingecko_token_contracts_canonical",
    materialized="view",
    database="GOLD",
    schema="COINGECKO_TOKEN_CONTRACTS",
    snowflake_warehouse='NEXT_GEN_XL'
) }}

{#
    GOLD VIEW — `(chain, contract_address)`-unique slice of
    `gold_coingecko_token_contracts`. The base table is keyed at the SCD2
    natural key `(coingecko_token_id, chain, contract_address)` because
    silver tracks change history per cg id; CoinGecko routinely keeps
    multiple cg ids pointing at the same on-chain contract (rebrands,
    bridge variants, OFT-style address-sharing, CG-side metadata bugs).

    Downstream consumers JOIN on `(chain, contract_address)` and need a
    deterministic single-row answer per pair. This view enforces that
    invariant via a 2-rule precedence and FAILS LOUD when neither rule
    resolves — by design.

    ====================================================================
    DEDUP RULES — 3-rule precedence (strict; no heuristic fallback)
    ====================================================================

    Rule 1 — `gold_protocol_contracts` cross-ref.
      If `gold_protocol_contracts` has an `is_current=true` row for
      `(chain, contract_address)` whose `token_symbol` matches the cg
      row's `token_symbol`, prefer that cg row. Authoritative for
      stablecoins + known protocol tokens.

    Rule 2a — `coingecko_canonical_overrides_seed` (non-NULL) lookup.
      If the seed has a row for `(chain, contract_address)` with a
      non-NULL `canonical_coingecko_token_id`, pick the cg row whose
      `coingecko_token_id` matches.

    Rule 2b — `coingecko_canonical_overrides_seed` (NULL) → EXPLICIT
              EXCLUSION.
      If the seed has a row for `(chain, contract_address)` with
      `canonical_coingecko_token_id IS NULL`, DROP the entire
      `(chain, contract_address)` from the view output. Use when CG
      metadata has no correct cg_id for the on-chain token (e.g.
      Tempo's pathUSD — all 4 cg ids on the contract are wrong).
      Pricing for the excluded contract is handled outside the CG
      dim (see seed `reason` field for the alternate source).

    Rule combination — when both rule 1 and rule 2a fire on the same
    pair, rule 2a acts as a tiebreaker WITHIN the rule-1 winners (cg
    rows that match BOTH pc symbol AND override id). This handles the
    case where multiple cg ids on the same contract share a
    `token_symbol` that pc also has (e.g. aptos BUIDL, plume wsrUSD).

    Fail-loud — if no rule resolves a collision, BOTH rows are emitted
    unchanged. The schema test
    `unique_canonical_chain_contract_address` (severity=error) then
    fails. The error message names the specific pair — engineer adds
    an override row to the seed (workflow + format documented in
    `gold/schema.yml` seed entry).

    Rationale for fail-loud over heuristic fallback (Approach 2 won the
    B2 deliberation, ratified per Chris msg 2566):

      - A form-fit fallback (alphabetic, source_rank, hash-bucket)
        would mask new CG-side metadata changes by silently picking a
        winner that may be wrong. The override seed forces an explicit
        engineer decision per collision, captured with a reason for
        future audit.
      - The override seed grows over time. Each row is a documented
        decision; the test acts as a perpetual canary on new
        collisions.

    ====================================================================
    PERFORMANCE NOTE
    ====================================================================

    Materialized as a VIEW deliberately — collision count is small
    (~16 pairs as of 2026-05-10) so the protocol_contracts join + seed
    LEFT JOIN are cheap relative to the cost of an incremental table.
    Promote to incremental table only if perf monitoring surfaces pain
    (e.g. cube refresh latency due to scan-on-every-query).

    ====================================================================
    USAGE
    ====================================================================

    Downstream models join on `(chain, contract_address)` ↔
    `vw_coingecko_token_contracts_canonical(chain, contract_address)`.
    That column pair is unique (test-enforced). Other columns
    (`coingecko_token_id`, `token_symbol`, `decimals`, …) carry the
    canonical-cg-row's values.

    See also:
      - `vw_coingecko_token_contracts_current` — full SCD2 current
        slice (NOT (chain, contract_address) unique; preserves all cg
        ids per pair).
      - `seeds/coingecko_canonical_overrides_seed.csv` — explicit
        override mappings.
#}

with current_contracts as (
    select
        coingecko_token_id,
        chain,
        contract_address,
        token_symbol,
        decimals,
        effective_start_ts,
        effective_end_ts,
        source_system,
        ingested_at,
        change_id,
        coingecko_contract_sk,
        attribute_hash,
        artemis_coingecko_contract_id
    from {{ ref('gold_coingecko_token_contracts') }}
    where is_current = true
),

protocol_contracts_lookup as (
    -- Rule 1: pc cross-ref. Match on (chain, lower(contract_address))
    -- + token_symbol equality (case-insensitive). Limit to one
    -- protocol_contracts row per (chain, contract_address, lower(token_symbol))
    -- so the LEFT JOIN below stays grain-preserving.
    select distinct
        chain,
        contract_address,
        lower(token_symbol) as token_symbol_lower
    from {{ ref('gold_protocol_contracts') }}
    where is_current = true
      and token_symbol is not null
),

overrides as (
    -- Rule 2 — explicit override seed. (chain, contract_address) →
    -- canonical_coingecko_token_id. Seed is uniquely keyed on
    -- (chain, contract_address) per its own schema test.
    --
    -- canonical_coingecko_token_id is NULLABLE:
    --   NON-NULL → rule 2a: pick the cg row matching this id.
    --   NULL     → rule 2b: EXCLUDE the (chain, contract_address)
    --              entirely from the view output. The downstream CTE
    --              filters out any pair flagged as excluded.
    select
        chain,
        contract_address,
        canonical_coingecko_token_id,
        canonical_coingecko_token_id is null as is_exclusion
    from {{ ref('coingecko_canonical_overrides_seed') }}
),

excluded_pairs as (
    -- Rule 2b — pairs explicitly excluded via NULL canonical id.
    -- Materialized as a separate CTE so the main filter stays
    -- declarative.
    select
        chain,
        contract_address
    from overrides
    where is_exclusion
),

ranked as (
    select
        c.*,
        -- Rule 1 match: pc has the same (chain, contract_address) AND
        -- the cg row's token_symbol matches pc's token_symbol.
        case
            when pc.chain is not null then 1
            else 0
        end as pc_match,
        -- Rule 2a match: override seed picks this exact cg id.
        -- (Rule 2b — NULL exclusion — is handled separately via the
        -- excluded_pairs CTE; rows in excluded pairs are filtered out
        -- entirely BEFORE the rule-1/rule-2a precedence runs.)
        case
            when o.canonical_coingecko_token_id = c.coingecko_token_id then 1
            else 0
        end as override_match
    from current_contracts c
    left join protocol_contracts_lookup pc
        on c.chain = pc.chain
       and c.contract_address = pc.contract_address
       and lower(c.token_symbol) = pc.token_symbol_lower
    left join overrides o
        on c.chain = o.chain
       and c.contract_address = o.contract_address
    -- Rule 2b — exclude pairs flagged with NULL canonical id.
    -- Implemented via anti-join so the entire pair is dropped
    -- regardless of the rule-1 / rule-2a outcome.
    left join excluded_pairs ex
        on c.chain = ex.chain
       and c.contract_address = ex.contract_address
    where ex.chain is null
)

-- Emit canonical winner per (chain, contract_address):
--   - pairs with a Rule 1 OR Rule 2 match → keep ONLY the matching row(s)
--   - pairs without any match → keep ALL rows (collision intact, test
--     fails loud, engineer adds override to seed).
--
-- For the rule-matched case we use a per-partition QUALIFY:
-- among rows in the same (chain, contract_address) partition, pick
-- the row with the highest match score (pc_match desc, override_match
-- desc). Pairs with all 0 scores fall through unchanged because all
-- rows tie at 0 and ROW_NUMBER would still pick "one" — to preserve
-- fail-loud, we DO NOT collapse 0-score pairs. We use a different
-- shape: keep rows where (a) at least one rule matched OR (b) no rule
-- matched anywhere in the partition (the un-resolved fail-loud case).

select
    artemis_coingecko_contract_id,
    coingecko_token_id,
    chain,
    contract_address,
    token_symbol,
    decimals,
    effective_start_ts,
    effective_end_ts,
    source_system,
    ingested_at,
    change_id,
    coingecko_contract_sk,
    attribute_hash
from (
    select
        r.*,
        max(pc_match) over (partition by chain, contract_address)        as max_pc_match_for_pair,
        max(override_match) over (partition by chain, contract_address)  as max_override_match_for_pair
    from ranked r
)
-- Precedence — strict, no heuristic fallback:
--   1. Both rules fire in the pair: keep rows matching BOTH (override
--      acts as the tiebreaker WITHIN pc-matched rows when pc's symbol
--      match isn't unique — multiple cg ids on the contract may share
--      a token_symbol that pc also carries).
--   2. Only pc fires: keep pc-matched rows. If multiple pc-matched
--      rows survive (rare — same symbol on >1 cg id, no override),
--      the test below fails and an override needs to be added.
--   3. Only override fires: keep override-matched rows.
--   4. Neither fires: all rows pass through; test fails loud and the
--      specific pair surfaces in the error message.
where
    case
        when max_pc_match_for_pair = 1 and max_override_match_for_pair = 1
            then pc_match = 1 and override_match = 1
        when max_pc_match_for_pair = 1
            then pc_match = 1
        when max_override_match_for_pair = 1
            then override_match = 1
        else
            true  -- fail-loud: no rule resolved this pair, emit all rows.
    end
