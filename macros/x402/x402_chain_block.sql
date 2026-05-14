{#-
    x402_chain_block — emit the 5-CTE per-chain pipeline used by
    fact_x402_all_txns.sql.

    For each chain, this produces (in order):
        <chain>_txns_deduped     — pull from fact_x402_<chain>_txns, dedup by tx_hash,
                                    exclude self-deals and addresses in
                                    dim_x402_excluded_addresses, apply incremental
                                    date filter.
        <chain>_txns_raw         — join categories_flattened + categories (preamble
                                    CTEs defined in the model).
        <chain>_txns_wallets     — flatten server_wallets array.
        <chain>_txns_aggregated  — group-by tx_hash, collect server_wallets +
                                    server_wallets_lower arrays for circular-txn
                                    detection.
        <chain>_txns             — final per-chain shape with circular_txn_flag,
                                    funded_by_seller_flag, fraud_flag and the
                                    ERROR-strip mirror on (category, category_source).

    Arguments
    ---------
    chain_name      str    Lower-snake chain name, must match the upstream
                           model name fact_x402_<chain_name>_txns AND the
                           `chain` column value in that model. Also used as
                           the `chain` literal in int_x402_funded_pairs and
                           dim_x402_excluded_addresses joins.
    case_sensitive  bool   Skip LOWER() on address comparisons. Required
                           for chains whose address format is case-sensitive:
                           Solana (base58) and XRPL/Ripple (base58check
                           r-addresses). All EVM chains use the default
                           (false).

    Calling-context CTEs required
    -----------------------------
    The macro references these CTEs by name and assumes they exist
    earlier in the calling model's WITH chain. Defining the macro call
    before these CTEs (or in a model that lacks them) produces a
    Snowflake "object does not exist" error at compile time, not a
    dbt parse error. Today only fact_x402_all_txns.sql calls this macro.

        categories             — (category, server_url) groups with
                                  full_server_url + category_source.
        categories_flattened   — one row per (server_wallet, category,
                                  server_url) for the join in _txns_raw.
        excluded_sellers       — (address, chain) seller blocklist.
        excluded_buyers        — (address, chain) buyer blocklist.
        {{ ref('int_x402_funded_pairs') }} — joined in _txns for the
                                  funded_by_seller_flag computation.

    Preserves contracts
    -------------------
    - excluded_sellers/buyers are NOT pre-lowered. The per-chain WHERE
      applies LOWER() only for case-insensitive chains via the lo/lc
      wrappers. Pre-lowering at the source would silently break Solana
      lookups.
    - category_source propagates through all 5 CTEs.
    - ERROR-strip mirroring on category_source matches the conditional
      on category in the final _txns CTE — contract: category='Other'
      via ERROR ↔ category_source=NULL.

    Known limitation
    ----------------
    MAX(category) / MAX(category_source) in _txns_aggregated is
    lexicographic, not priority-based. If a seller wallet appears in
    multiple (category, server_url) groups in categories_flattened, the
    final per-tx row gets the alphabetically-max category. Acceptable
    today because most sellers map 1:1 to (category, server_url) — but
    if multi-category sellers become common, replace MAX with a
    FIRST_VALUE windowed by an explicit priority (e.g. manual > llm).
    Tracked as a separate concern from this refactor.
-#}
{% macro x402_chain_block(chain_name, case_sensitive=False) %}
{#- Snowflake LOWER() wrapper — empty when chain is case-sensitive (Solana, Ripple) -#}
{%- set lo = '' if case_sensitive else 'LOWER(' -%}
{%- set lc = '' if case_sensitive else ')' -%}

, {{ chain_name }}_txns_deduped AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , seller_address AS original_seller_address
        , amount_usd
        , buyer_address
    FROM {{ ref('fact_x402_' ~ chain_name ~ '_txns') }}
    WHERE amount_usd > 0
        -- Exclude self-dealing: facilitator acting as buyer
        AND {{ lo }}facilitator_address{{ lc }} != {{ lo }}buyer_address{{ lc }}
        AND NOT EXISTS (
            SELECT 1 FROM excluded_sellers
            WHERE chain = '{{ chain_name }}' AND {{ lo }}address{{ lc }} = {{ lo }}seller_address{{ lc }}
        )
        AND NOT EXISTS (
            SELECT 1 FROM excluded_buyers
            WHERE chain = '{{ chain_name }}' AND {{ lo }}address{{ lc }} = {{ lo }}buyer_address{{ lc }}
        )
        {% if is_incremental() %}
            {% set backfill_chains = var('backfill_chains', []) %}
            {% if chain_name not in backfill_chains %}
                {% if var('backfill_date', none) %}
                    -- Backfill from specified date
                    AND date >= '{{ var("backfill_date") }}'::DATE
                {% else %}
                    -- Reprocess previous 3 days to catch late-arriving data
                    AND date >= DATEADD('day', -3, CURRENT_DATE())
                {% endif %}
            {% endif %}
            {# If chain is in backfill_chains, no date filter = full refresh for this chain #}
        {% endif %}
    QUALIFY ROW_NUMBER() OVER (
        PARTITION BY tx_hash
        ORDER BY amount_usd DESC
    ) = 1
)
, {{ chain_name }}_txns_raw AS (
    SELECT
        f.date
        , f.chain
        , f.facilitator_name
        , f.tx_hash
        , f.token_address
        , f.token_symbol
        , f.original_seller_address
        , f.amount_usd
        , f.buyer_address
        , cf.category
        , cf.category_source
        , cf.server_url
        , COALESCE(cf.full_server_url, c.full_server_url) AS full_server_url
        , c.server_wallets
    FROM {{ chain_name }}_txns_deduped f
    LEFT JOIN categories_flattened cf
        ON {{ lo }}f.original_seller_address{{ lc }} = {{ lo }}cf.server_wallet{{ lc }}
    LEFT JOIN categories c
        ON cf.category = c.category
        AND cf.server_url = c.server_url
)
, {{ chain_name }}_txns_wallets AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , category
        , category_source
        , server_url
        , full_server_url
        , flattened.value::STRING AS server_wallet
    FROM {{ chain_name }}_txns_raw
    , LATERAL FLATTEN(input => COALESCE(server_wallets, ARRAY_CONSTRUCT(original_seller_address))) AS flattened
)
, {{ chain_name }}_txns_aggregated AS (
    SELECT
        date
        , chain
        , facilitator_name
        , tx_hash
        , token_address
        , token_symbol
        , original_seller_address
        , amount_usd
        , buyer_address
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets
        {%- if case_sensitive %}
        -- Case-sensitive chain (Solana base58 / XRPL r-address) — reuse original-case array; no LOWER variant.
        , ARRAY_DISTINCT(ARRAY_AGG(server_wallet) WITHIN GROUP (ORDER BY server_wallet)) AS all_server_wallets_compared
        {%- else %}
        , ARRAY_DISTINCT(ARRAY_AGG(LOWER(server_wallet)) WITHIN GROUP (ORDER BY LOWER(server_wallet))) AS all_server_wallets_compared
        {%- endif %}
        , MAX(category) AS category
        , MAX(category_source) AS category_source
        , MAX(server_url) AS server_url
        , MAX(full_server_url) AS full_server_url
    FROM {{ chain_name }}_txns_wallets
    GROUP BY date, chain, facilitator_name, tx_hash, token_address, token_symbol, original_seller_address, amount_usd, buyer_address
)
, {{ chain_name }}_txns AS (
    SELECT
        t.date
        , t.chain
        , t.facilitator_name
        , t.tx_hash
        , t.token_address
        , t.token_symbol
        , COALESCE(t.all_server_wallets, ARRAY_CONSTRUCT(t.original_seller_address)) AS seller_address
        , COALESCE(CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category END, 'Other') AS category
        -- Mirror the ERROR-strip on category_source so the contract holds: category='Other' via ERROR ↔ category_source=NULL.
        , CASE WHEN t.category LIKE 'ERROR:%' THEN NULL ELSE t.category_source END AS category_source
        , t.server_url
        , t.full_server_url
        , t.amount_usd
        , t.buyer_address
        , CASE
            WHEN ARRAY_CONTAINS({{ lo }}t.buyer_address{{ lc }}::VARIANT, COALESCE(t.all_server_wallets_compared, ARRAY_CONSTRUCT({{ lo }}t.original_seller_address{{ lc }})))
            THEN 1
            ELSE 0
          END AS circular_txn_flag
        , CASE
            WHEN fp.buyer_address IS NOT NULL THEN 1
            ELSE 0
          END AS funded_by_seller_flag
        , CASE
            WHEN ARRAY_CONTAINS({{ lo }}t.buyer_address{{ lc }}::VARIANT, COALESCE(t.all_server_wallets_compared, ARRAY_CONSTRUCT({{ lo }}t.original_seller_address{{ lc }})))
               OR fp.buyer_address IS NOT NULL
            THEN 1
            ELSE 0
          END AS fraud_flag
    FROM {{ chain_name }}_txns_aggregated t
    LEFT JOIN {{ ref('int_x402_funded_pairs') }} fp
        ON {{ lo }}t.buyer_address{{ lc }} = fp.buyer_address
        AND {{ lo }}t.original_seller_address{{ lc }} = fp.seller_address
        AND fp.chain = '{{ chain_name }}'
        AND t.date = fp.date
)
{% endmacro %}
