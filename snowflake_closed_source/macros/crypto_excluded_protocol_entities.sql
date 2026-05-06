{% macro crypto_excluded_protocol_entities() %}
{#
    Single source of truth for the protocol-domain entity exclusion list
    used by the insights flag system.

    These entities are registered as `domain='protocol'` upstream (in
    CORE_CATALOGCACHE) but they're pure equities or financial-index
    aggregators with no crypto-native metrics — only equity-flavored
    ones (EQ_*, LATEST_*, MC, SHARE_VOLUME). Without this filter they
    surface on the crypto Insights pages alongside actual crypto
    protocols (e.g. "IBKR's Mc Hits a New All-Time High" appearing on
    the crypto ATH page), which misrepresents the page's domain.

    Excluded entities (curated; add as identified):
      - block:           Block Inc / Square — fintech, no on-chain product surface
      - charles_schwab:  brokerage; crypto exposure is via 3rd-party ETFs only
      - chime:           consumer fintech, no crypto
      - dave:            consumer fintech, no crypto
      - etoro:           brokerage; crypto trading but no on-chain product
      - ibkr:            Interactive Brokers — pure brokerage stock
      - nasdaq100:       index aggregator, not a company
      - nubank:          Brazilian consumer fintech
      - sofi:            consumer fintech

    NOT excluded (crypto-equity bridges with mixed metrics) — these stay
    in domain='protocol' because they have legitimate crypto-native
    activity to surface (Coinbase's spot/perp volume, Circle's
    stablecoin metrics, Robinhood's tokenization, Galaxy's etc.). Their
    EQ_*-prefixed metrics still flow through but are caught by the
    regular metric exclusion list / flag pipeline.

    Emits a SQL fragment (a `(VALUES ...)` table expression) intended
    to be referenced like:
        WHERE LOWER(entity_id) NOT IN (SELECT column1 FROM {{ crypto_excluded_protocol_entities() }})
#}
(VALUES
    ('block'),
    ('charles_schwab'),
    ('chime'),
    ('dave'),
    ('etoro'),
    ('ibkr'),
    ('nasdaq100'),
    ('nubank'),
    ('sofi')
)
{% endmacro %}
