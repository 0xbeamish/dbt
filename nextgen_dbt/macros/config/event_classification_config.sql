{#
    Event classification config — two-tier system for classifying EVM events.

    Returns a dict with two keys:
      - by_event_name: Blanket rules keyed by ABI event name (e.g., Transfer → erc20_transfer)
      - by_signature: Targeted overrides keyed by (topic_zero, indexed_topic_count)

    Three classification columns per entry:
      - event_category: Broad routing bucket (token_transfer, approval, swap, other).
                        Used in downstream WHERE clauses to select the event universe.
      - event_type: Specific classification per signature. Used as the key into
                    extraction configs (e.g., token_transfer_extraction_config).
      - event_subtype: Semantic qualifier, set ONLY when the signature itself determines
                       the meaning (e.g., Issue = always a mint). NULL when instance-dependent
                       (e.g., Transfer — mint/burn depends on actual addresses).

    Tier precedence: by_signature overrides take priority over by_event_name blanket rules.
    This allows broad event names (Issue, Redeem) to be classified as 'other' by default,
    with only specific confirmed signatures promoted to 'token_transfer'.

    Used by:
      - bronze_events_metadata (compute classification at ingest)
      - silver_events_metadata (included in attribute_hash → SCD2 propagation)
      - gold_events_metadata (pass through)
      - fact_evm_token_transfers (filter by event_category, extract by event_type)

    To add a new token transfer event:
      1. Add a by_signature entry here with the correct event_type + event_subtype
      2. Add a matching extraction rule in token_transfer_extraction_config()
      Change propagates through SCD2 → metadata_recency → token_transfers.

    TODO: Consolidate classification + extraction into a single VARIANT column on
    dim_events during full dim rebuild. See GitHub Issue for architecture plan.
#}

{% macro event_classification_config() %}
  {#- Tier 1: Blanket rules by event_name.
      event_subtype is None when the signature alone can't determine semantics.
      These apply to ALL signatures sharing this event_name unless overridden by Tier 2. -#}
  {%- set by_event_name = {
      'Transfer':       {'event_category': 'token_transfer', 'event_type': 'erc20_transfer',  'event_subtype': none},
      'Approval':       {'event_category': 'approval',       'event_type': 'single_approval',  'event_subtype': none},
      'ApprovalForAll': {'event_category': 'approval',       'event_type': 'all_approval',     'event_subtype': none},
      'Swap':           {'event_category': 'swap',            'event_type': 'generic_swap',     'event_subtype': none}
  } -%}

  {#- Tier 2: Targeted overrides by (topic_zero, indexed_topic_count).
      These take precedence over Tier 1. Used for event_names that are too broad
      to classify blanket — e.g., "Issue" and "Redeem" have 261 ABI variants,
      most of which are NOT token transfers (protocol lifecycle events).

      Only specific confirmed signatures are promoted to token_transfer here.
      Each entry MUST have a corresponding extraction rule in token_transfer_extraction_config().

      Rationale for each entry:
      - Tether USDT emits ONLY Issue/Redeem for mints/burns — no co-occurring Transfer event.
        Without these, Tether mint/burn volume is missed entirely.
      - Compound cToken Issue is standalone on some chains (no co-occurring Transfer).
      - 95% of non-Tether Redeems DO have a co-occurring Transfer event, so blanket
        classification of all Redeem events would be overbroad. -#}
  {%- set by_signature = [
      {'topic_zero': '0xcb8241adb0c3fdb35b70c24ce35c5eb0c17af7431c99f827d44a445ca624176a',
       'indexed_topic_count': 0,
       'event_category': 'token_transfer', 'event_type': 'tether_nonstandard_mint', 'event_subtype': 'mint',
       '_note': 'Tether-style Issue: Issue(uint256 _amount)'},

      {'topic_zero': '0x702d5967f45f6513a38ffc42d6ba9bf230bd40e8f53b16363c7eb4fd2deb9a44',
       'indexed_topic_count': 0,
       'event_category': 'token_transfer', 'event_type': 'tether_nonstandard_burn', 'event_subtype': 'burn',
       '_note': 'Tether-style Redeem: Redeem(uint256 _amount)'},

      {'topic_zero': '0xc65a3f767206d2fdcede0b094a4840e01c0dd0be1888b5ba800346eaa0123c16',
       'indexed_topic_count': 0,
       'event_category': 'token_transfer', 'event_type': 'compound_nonstandard_mint', 'event_subtype': 'mint',
       '_note': 'cToken Issue: Issue(address account, uint256 amount) — itc=0'},

      {'topic_zero': '0xc65a3f767206d2fdcede0b094a4840e01c0dd0be1888b5ba800346eaa0123c16',
       'indexed_topic_count': 1,
       'event_category': 'token_transfer', 'event_type': 'compound_nonstandard_mint', 'event_subtype': 'mint',
       '_note': 'cToken Issue: Issue(address account, uint256 amount) — itc=1'}
  ] -%}

  {{ return({'by_event_name': by_event_name, 'by_signature': by_signature}) }}
{% endmacro %}
