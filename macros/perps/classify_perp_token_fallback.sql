{#
  Venue-AGNOSTIC fallback CASE for perp-token classification.

  Used by per-venue ez_*_metrics_by_token_type models AFTER the seed
  lookup against `dim_perp_tokens` produces NULL. Returns a string
  expression that classifies via:

    1. Bare 3-letter ISO 4217 forex codes (USD, EUR, JPY, ...)
    2. Forex pair regex (USDJPY, EURGBP, ...)
    3. Stablecoin regex catch-all (USDxxx pattern)
    4. HIP-3-style namespace catch-all for Commodities (XYZ:GOLD,
       FLX:OIL, ...) — only fires when `namespace_u_expr` is non-null
       and matches a HIP-3 deployer namespace AND sym is a known
       commodity name
    5. Equity-ticker catch-all for de-namespaced single-stock symbols
       (NVDA, TSLA, AAPL via `^[A-Z]{1,5}$` regex) — fires last so
       crypto-native symbols seeded above win first
    6. 'Others' otherwise

  Earlier versions had a branch 5 that classified any HIP-3 deployer
  namespace symbol as 'Equities' regardless of what the symbol was.
  Removed because:
    - Empirically every symbol it caught was already 1–5 letters and
      handled by the equity-ticker regex (branch 6 → now 5).
    - HIP-3 deployers list mixed long-tail assets (commodities, pre-IPO
      equity, indices, occasional memecoins), so "namespace → Equities"
      is wrong for any 6+ letter asset that misses the seed. Better to
      fall through to 'Others' and let the Others-bucket sentinel test
      flag seed gaps.

  Args:
    sym_expr — SQL expression producing the canonical sym (already
               uppercased, U-prefix stripped, namespace stripped)
    namespace_u_expr — SQL expression producing the HIP-3 namespace
               (e.g., 'XYZ', 'FLX', 'KM', 'CASH', 'PARA', 'VNTL') or
               NULL for venues without namespace prefixes (Lighter,
               HIP-3 standalone). Default NULL disables the namespace
               branches.
#}

{% macro classify_perp_token_fallback(sym_expr, namespace_u_expr='NULL') %}
    CASE
        -- (1) Bare 3-letter ISO 4217 forex codes
        WHEN {{ sym_expr }} IN (
            'USD', 'EUR', 'JPY', 'GBP', 'AUD', 'CAD',
            'CHF', 'CNY', 'HKD', 'SGD', 'NZD'
        )
            THEN 'Forex'
        -- (2) Forex 6-letter pair (USDJPY, EURGBP, etc.)
        WHEN regexp_like(
            {{ sym_expr }},
            '^(USD|EUR|JPY|GBP|AUD|CAD|CHF|CNY|HKD|SGD|NZD)[A-Z]{3}$'
        )
            THEN 'Forex'
        -- (3) Stablecoin catch-all (USDxxx pattern)
        WHEN regexp_like({{ sym_expr }}, '^USD[A-Z0-9]{0,4}$')
            THEN 'Stablecoins'
        -- (4) HIP-3 namespace + commodity-sym → Commodities
        WHEN {{ namespace_u_expr }} IN ('FLX', 'XYZ', 'KM', 'CASH')
            AND {{ sym_expr }} IN (
                'GOLD', 'SILVER', 'OIL', 'WTI', 'BRENT', 'BRENTOIL',
                'CL', 'NATGAS', 'USOIL', 'CRUDE', 'NG', 'GAS',
                'COPPER', 'PLATINUM', 'PALLADIUM',
                'ALUMINIUM', 'ALUMINUM', 'URANIUM'
            )
            THEN 'Commodities'
        -- (5) De-namespaced single-stock ticker catch-all (NVDA, TSLA,
        -- AAPL, MSFT, V, MA, JPM, BAC, GS, etc.). Only triggers AFTER
        -- all crypto / commodity / forex / stablecoin paths above had a
        -- chance to match via seed lookup or earlier branches.
        WHEN regexp_like({{ sym_expr }}, '^[A-Z]{1,5}$')
            THEN 'Equities'
        ELSE 'Others'
    END
{% endmacro %}
