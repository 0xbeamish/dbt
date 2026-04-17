{% test chain_coverage(model, column_name, expected_unmapped=[]) %}

{#
  Generic test: every value in `column_name` on `model` must have a mapping in
  gold_chains_metadata. Fails when source rows would be silently dropped by a
  downstream INNER JOIN to the chains lookup.

  WHY THIS EXISTS
  ---------------
  Downstream gold/aggregation models join evidence labels to gold_chains_metadata
  via INNER JOIN on `chain`. If a label provider ships a chain we have not yet
  added to gold_chains_metadata (e.g. a brand-new L2), those rows are dropped
  with no error and no log line — the row counts simply look "fine". Weeks
  later, a downstream consumer notices missing addresses for that chain.

  This test converts that silent data-loss bug into a loud schema-test failure
  with the offending chain name in the output. It runs at the RAW layer so the
  problem is caught before it propagates through bronze → silver → gold →
  unified_evidence_labels.

  USAGE EXAMPLE (from labels/applications/dune/raw_schema.yml)
  ------------------------------------------------------------
      - name: chain
        description: "Blockchain name"
        tests:
          # Solana exists in Dune source (102 rows) but is not in gold_chains_metadata
          - chain_coverage:
              expected_unmapped: ['solana']

  WHAT IT COMPILES TO
  -------------------
      with source_chains as (
          select distinct lower(chain) from raw_dune_application where chain is not null
      ),
      mapped_chains as (
          select lower(chain) from gold_chains_metadata where is_current = true
      ),
      expected_unmapped_set as (
          select column1::varchar as chain from values ('solana')
      )
      select sc.chain as unmapped_chain
      from source_chains sc
      left join mapped_chains   mc on sc.chain = mc.chain
      left join expected_unmapped_set eu on sc.chain = eu.chain
      where mc.chain is null and eu.chain is null

  Non-empty result = test failure. Each returned row is an unmapped chain that
  needs either (a) an entry added to gold_chains_metadata, or (b) addition to
  expected_unmapped if we're intentionally not mapping it yet.

  PARAMS
  ------
    column_name       — column on `model` holding the chain name
    expected_unmapped — allow-list of chains we knowingly ingest but do not
                        propagate downstream (prevents the test from blocking
                        merges on accepted gaps)
#}

with source_chains as (
    select distinct lower({{ column_name }}) as chain
    from {{ model }}
    where {{ column_name }} is not null
),

mapped_chains as (
    select lower(chain) as chain
    from {{ ref('gold_chains_metadata') }}
    where is_current = true
),

expected_unmapped_set as (
    {% if expected_unmapped %}
        select column1::varchar as chain from values
        {% for chain in expected_unmapped %}
            ('{{ chain | lower }}'){% if not loop.last %},{% endif %}
        {% endfor %}
    {% else %}
        select null::varchar as chain where false
    {% endif %}
)

select sc.chain as unmapped_chain
from source_chains sc
left join mapped_chains mc on sc.chain = mc.chain
left join expected_unmapped_set eu on sc.chain = eu.chain
where mc.chain is null
  and eu.chain is null

{% endtest %}
