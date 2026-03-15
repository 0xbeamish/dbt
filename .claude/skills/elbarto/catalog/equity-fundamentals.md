# Equity Fundamentals — GOLD Database

### GOLD.CAPIQ.GOLD_CAPIQ_FINANCIAL_METRICS
<!-- huntress:auto — do not edit this block -->
- **Database:** GOLD
- **Schema:** CAPIQ
- **Rows:** ~2.95 billion
- **Columns:** CIK (VARCHAR), SPGLOBAL_COMPANY_ID (NUMBER), METRIC_NAME (VARCHAR), VALUE (NUMBER), FISCAL_PERIOD (VARCHAR), FISCAL_YEAR (NUMBER), DATA_SOURCE (VARCHAR), SECTION (VARCHAR), PARENT_KEY (VARCHAR), LINE_TYPE (VARCHAR), DEPTH (NUMBER), and additional columns from a 28-column table
- **Safety tier:** Large
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Historical financial metrics for public equities. Contains both GAAP and non-GAAP metrics from S&P Global CapIQ and Visible Alpha. This is the primary table for fundamental financial data.
- **Mandatory filters:** ALWAYS filter by company identifier (CIK or SPGLOBAL_COMPANY_ID) AND FISCAL_PERIOD type. Without company filter, even LIMIT 100K returns arbitrary data.
- **Enum values:**
  - DATA_SOURCE: 'spglobal_capiq', 'visible_alpha'
  - FISCAL_PERIOD: Q1, Q2, Q3, Q4, FY, LTM, H2
- **Common metrics:** total_revenue, gross_profit, operating_income, net_income, ebitda, free_cash_flow, total_shares_outstanding
- **Gotchas:** Join to VA tables via SPGLOBAL_COMPANY_ID (use VACOMPANY) or CIK (use CIQSYMBOL)
<!-- /annotations -->

### GOLD.EQUITIES.FACT_EQUITIES_NARRATIVES
<!-- huntress:auto — do not edit this block -->
- **Database:** GOLD
- **Schema:** EQUITIES
- **Rows:** ~22.4 million
- **Columns:** CIK (VARCHAR), EVENT_DATE (DATE), NARRATIVE_TYPE (VARCHAR), NARRATIVE_TEXT (VARCHAR), COMPANY_NAME (VARCHAR), TICKER (VARCHAR)
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Earnings call transcripts, press releases, and other corporate narratives. Primary source for qualitative analysis of management commentary.
- **Mandatory filters:** Filter by CIK for company-specific queries. Use EVENT_DATE for date range filtering.
- **Enum values:**
  - NARRATIVE_TYPE: earnings_call_transcript, press_release, etc.
- **Gotchas:** Join key is CIK (to GOLD_CAPIQ_FINANCIAL_METRICS and to CIQSYMBOL). Use EVENT_DATE DESC for most recent transcripts.
<!-- /annotations -->
