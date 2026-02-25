{{ config(
    enabled=false,
    group="unichain"
) }}

-- Silver layer: DEPRECATED for Unichain blocks
-- All schema alignment done in Bronze; Gold reads directly from Bronze
-- No enrichment needed for blocks (self-contained data)

select null as deprecated
