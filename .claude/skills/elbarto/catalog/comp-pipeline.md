# Comp Pipeline — DLT_LANDING Database

### RAW_ARTEMIS_COMPS_CURATED_COMPS
<!-- huntress:auto — do not edit this block -->
- **Database:** DLT_LANDING
- **Schema:** COMPS_PIPELINE
- **Rows:** ~50K
- **Columns:** RUN_ID (NUMBER), TICKER (VARCHAR), SEGMENT_LABEL (VARCHAR), COMP_TICKER (VARCHAR), COMP_NAME (VARCHAR), IS_PUBLIC (BOOLEAN), RANK_POSITION (NUMBER), OVERALL_SCORE (NUMBER), INCLUSION_RATIONALE (VARCHAR)
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Pre-curated comparable companies for 338 subject companies. Each subject has comps organized by business segment with relevance scores.
- **Gotchas:** Use latest RUN_ID per ticker — `WHERE TICKER = 'AAPL' AND RUN_ID = (SELECT MAX(RUN_ID) FROM DLT_LANDING.COMPS_PIPELINE.RAW_ARTEMIS_COMPS_CURATED_COMPS WHERE TICKER = 'AAPL')`
- **Query pattern:** `ORDER BY SEGMENT_LABEL, RANK_POSITION`
<!-- /annotations -->

### RAW_ARTEMIS_COMPS_ALIGNED_METRICS
<!-- huntress:auto — do not edit this block -->
- **Database:** DLT_LANDING
- **Schema:** COMPS_PIPELINE
- **Rows:** ~20K
- **Columns:** RUN_ID (NUMBER), TICKER (VARCHAR), SEGMENT_LABEL (VARCHAR), CONCEPT_NAME (VARCHAR), CONCEPT_DESCRIPTION (VARCHAR), UNIT (VARCHAR), COVERAGE_PCT (NUMBER), METRIC_MAPPINGS_JSON (VARIANT), SORT_ORDER (NUMBER)
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Aligned operating KPIs across comparable companies. Maps concept-level metrics to company-specific CapIQ metric names.
- **Gotchas:** METRIC_MAPPINGS_JSON maps {ticker: {capiq_metric_name, data_item_id}} for each comp
- **Query pattern:** `WHERE TICKER = 'AAPL' AND RUN_ID = ? ORDER BY SEGMENT_LABEL, SORT_ORDER`
<!-- /annotations -->
