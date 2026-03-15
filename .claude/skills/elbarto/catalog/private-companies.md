# Private Companies — DLT_LANDING Database

### DLT_LANDING.PRIVATE_COMPANY_EXTRACTION.RAW_METRICS

<!-- huntress:auto — do not edit this block -->
**Table:** `DLT_LANDING.PRIVATE_COMPANY_EXTRACTION.RAW_METRICS`

**Database:** DLT_LANDING
**Schema:** PRIVATE_COMPANY_EXTRACTION
**Rows:** ~11,500
**Tier:** Small

**Columns:**
- `COMPANY_NAME` (VARCHAR) — Name of the private company
- `METRIC_NAME` (VARCHAR) — Financial metric identifier
- `METRIC_VALUE` (NUMBER) — Numeric value of the metric
- `YEAR` (NUMBER) — Year of the data point
- `SOURCE` (VARCHAR) — Source of the extracted data

**Business Context:** Financial metrics for 24 private pre-IPO companies. Data extracted from various sources. Useful for private comp analysis alongside public company data.

**Gotchas:** Small table, no special filters needed. Data coverage varies by company.
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
Use this table for comparative analysis with the public company metrics in GOLD.EQUITIES. Helpful for pre-IPO company benchmarking and valuation work.
<!-- /annotations -->
