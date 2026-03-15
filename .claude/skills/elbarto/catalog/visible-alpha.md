# Visible Alpha Estimates — SPGLOBAL_TRIAL Database

### SPGLOBAL_TRIAL.XPRESSFEED.VACONSENSUSSDLATEST
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~111M
- **Columns:** VACOMPANYID, PARAMETERID, REVISIONDATE, PERIOD, CALENDARPERIOD, PERIODTYPE, MEAN, NUMBEROFBROKERS, MIN, MAX, MEDIAN, STANDARDDEVIATION, MEANEXMIN, MEANEXMAX, MEANEXMINMAX, FIRSTQUARTILE, THIRDQUARTILE
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Standardized sell-side consensus estimates. The primary table for analyst estimate data (revenue, EBITDA, EPS, FCF, etc.) across all covered companies. Use for forward estimates, revision tracking, and consensus dispersion analysis.
- **Mandatory filters:** ALWAYS filter by VACOMPANYID + PERIODTYPE. Without these, queries will scan the full ~111M rows.
- **Enum values:**
  - PERIODTYPE: FY (fiscal year), CY (calendar year), RP (rolling — includes LTM and NTM)
  - PERIOD examples: FY-2025, 1QFY-2026, CY-2025, NTMU, LTM
- **Scale:** 10,436 distinct companies, 1,084 distinct standardized parameters
- **Gotchas:** Parameter names are NOT stored in this table. To get PARAMETERNAME, join to VAMETASD on (VACOMPANYID, PARAMETERID). Forgetting this join is the most common mistake.
- **Revision analysis:** Filter by REVISIONDATE to compare how estimates changed at different points in time (e.g., pre- vs post-earnings estimate walk).
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.VACONSENSUSCDLATEST
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~77M
- **Columns:** VACOMPANYID, PARAMETERID, REVISIONDATE, PERIOD, CALENDARPERIOD, PERIODTYPE, MEAN, NUMBEROFBROKERS, MIN, MAX, MEDIAN, STANDARDDEVIATION, MEANEXMIN, MEANEXMAX, MEANEXMINMAX, FIRSTQUARTILE, THIRDQUARTILE
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Company-defined consensus estimates. Contains granular, company-specific KPIs reported by management (e.g., segment ARPU, ASP by product line, subscriber counts, unit volumes). Complements VACONSENSUSSDLATEST for deep-dive segment analysis.
- **Mandatory filters:** ALWAYS filter by VACOMPANYID + PERIODTYPE. Without these, queries will scan the full ~77M rows.
- **Enum values:**
  - PERIODTYPE: FY (fiscal year), CY (calendar year) only — no RP (rolling) unlike SDLATEST
- **Scale:** 1,580,931 distinct parameters — vastly more granular than standardized (~1,084 params)
- **Gotchas:** Parameter names are in VAMETACD, NOT VAMETASD. This is a different metadata table than SDLATEST. Using the wrong metadata join table is a common error.
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.VAACTUALSSDLATEST
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~74M
- **Columns:** VACOMPANYID, PARAMETERID, REVISIONDATE, PERIOD, CALENDARPERIOD, PERIODTYPE, VALUE, MODEOFCALCULATION, MEAN, NUMBEROFBROKERS, MIN, MAX, MEDIAN, STANDARDDEVIATION, MEANEXMIN, MEANEXMAX, MEANEXMINMAX, FIRSTQUARTILE, THIRDQUARTILE
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Standardized actual reported values. Same structure as consensus tables but adds VALUE (the reported actual) and MODEOFCALCULATION. Primary use case is beat/miss analysis — compare VALUE against consensus MEAN or MEDIAN from VACONSENSUSSDLATEST.
- **Mandatory filters:** ALWAYS filter by VACOMPANYID + PERIODTYPE. Without these, queries will scan the full ~74M rows.
- **Enum values:**
  - MODEOFCALCULATION: FILINGS (directly from SEC/regulatory filings), VA_COMPUTED (calculated by Visible Alpha), MODE (modal value), CONSENSUS (consensus-derived)
- **Beat/miss pattern:** JOIN this table to VACONSENSUSSDLATEST on (VACOMPANYID, PARAMETERID, PERIOD) and compute VALUE - MEAN to get the surprise.
- **Gotchas:** Join to VAMETASD on (VACOMPANYID, PARAMETERID) to get parameter names — same as VACONSENSUSSDLATEST.
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.VACOMPANY
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** 10,847
- **Columns:** VACOMPANYID, COMPANYID, VATICKER, BLOOMBERGTICKER, COMPANYNAME, FISCALYEARENDMONTH, BASECURRENCY, STATUSID
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** The primary company lookup / resolution table for all Visible Alpha queries. Translates tickers to VACOMPANYID (required for all VA tables) and to COMPANYID (required for CIQ joins).
- **Lookup pattern:** Ticker → VACOMPANYID → all VA tables. Ticker → COMPANYID → CIQCOMPANY, CIQSYMBOL.
- **Enum values:**
  - STATUSID: 1 = Active, 8 = Acquired
- **VATICKER quirks:** Sometimes has exchange suffixes like _US, _MX, _US-ACQUIRED. Always try exact match first (e.g., `VATICKER = 'AAPL'`), then fall back to LIKE match (e.g., `VATICKER LIKE 'AAPL%'`) if no result.
- **Useful fields:** FISCALYEARENDMONTH for aligning fiscal vs calendar periods; BASECURRENCY for multi-currency normalization.
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.VAMETASD
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~2.1M
- **Columns:** VACOMPANYID, PARAMETERID, PARAMETERNAME, CURRENCY, SCALEID, UNITID
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Metadata for standardized parameters. Required join to get human-readable parameter names from VACONSENSUSSDLATEST and VAACTUALSSDLATEST. Also provides scale and unit context for interpreting numeric values.
- **Join key:** (VACOMPANYID, PARAMETERID) — joins to VACONSENSUSSDLATEST and VAACTUALSSDLATEST on the same composite key.
- **Scale:** 676 distinct parameter names, 1,098 distinct parameter IDs (some parameters have company-level variants).
- **Common PARAMETERNAME values:** "Total revenue", "Total revenue, Primary", "EBITDA", "Net income", "EPS", "Free cash flow"
- **Scale/unit resolution:** Join SCALEID to VASCALE and UNITID to VAUNIT to convert raw values to proper units (e.g., SCALEID 7 = Millions, 8 = Billions).
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.VAMETACD
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~1.6M
- **Columns:** VACOMPANYID, PARAMETERID, PARAMETERNAME, CURRENCY, SCALEID, UNITID
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Metadata for company-defined parameters. Required join to get parameter names from VACONSENSUSCDLATEST. Contains the granular, company-specific KPI names that management defines.
- **Join key:** (VACOMPANYID, PARAMETERID) — joins to VACONSENSUSCDLATEST on the same composite key.
- **Example PARAMETERNAME values:** "ARPU - Apple Arcade", "ASP - iPhone", "Revenue - Cloud Services", "Paid subscribers - Disney+", "Units sold - Model Y"
- **Gotchas:** Do NOT use VAMETASD for CD table joins. VAMETASD covers standardized parameters only; VAMETACD covers company-defined parameters only. They are separate namespaces.
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.VACDSDMAPPING
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~1.3M
- **Columns:** VACOMPANYID, CDPARAMETERID, SDPARAMETERID, DIRECTMAPPING
- **Safety tier:** Medium
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Crosswalk table mapping company-defined (CD) parameters to their standardized (SD) equivalents. Use this to understand which granular segment metrics roll up into a given standardized line item.
- **Use case:** Given a standardized parameter (e.g., "Total revenue"), find all the company-defined segment parameters that map to it for a specific company. Useful for segment revenue attribution.
- **DIRECTMAPPING:** Flag indicating whether the CD parameter maps directly (1:1) to the SD parameter vs. being one of multiple contributors.
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.CIQCOMPANY
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~37.5M
- **Columns:** COMPANYID, COMPANYNAME, CITY, COUNTRYID, SIMPLEINDUSTRYID, YEARFOUNDED
- **Safety tier:** Large
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** S&P Global Capital IQ master company universe. Contains firmographic data (city, country, industry, founding year) for ~37.5M entities worldwide.
- **MANDATORY:** Never full-scan this table. Always filter by a specific COMPANYID obtained from VACOMPANY.COMPANYID. Full scans are extremely expensive on a 37.5M-row table.
- **Lookup pattern:** VACOMPANY.COMPANYID → CIQCOMPANY.COMPANYID for industry, country, and other firmographic data.
<!-- /annotations -->

---

### SPGLOBAL_TRIAL.XPRESSFEED.CIQSYMBOL
<!-- huntress:auto — do not edit this block -->
- **Database:** SPGLOBAL_TRIAL
- **Schema:** XPRESSFEED
- **Rows:** ~454K
- **Columns:** SYMBOLID, SYMBOLTYPEID, SYMBOLVALUE, RELATEDCOMPANYID, ACTIVEFLAG
- **Safety tier:** Small
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- **Business context:** Symbol/identifier lookup for CIQ companies. Used primarily to retrieve SEC CIK numbers from a CIQ COMPANYID, enabling joins to GOLD.CAPIQ tables that use CIK as the primary key.
- **CIK lookup pattern:** `WHERE RELATEDCOMPANYID = <companyid> AND SYMBOLTYPEID = 21 AND ACTIVEFLAG = 1`
- **Enum values:**
  - SYMBOLTYPEID 21 = SEC CIK
  - ACTIVEFLAG: 1 = active/current identifier
- **RELATEDCOMPANYID:** Foreign key to CIQCOMPANY.COMPANYID (and VACOMPANY.COMPANYID).
<!-- /annotations -->

---

### Reference Tables (Small — read-safe, no filters required)

<!-- huntress:auto — do not edit this block -->
- **VASECTOR** — 11 rows: VASECTORID, VASECTOR. Sector taxonomy (Technology, Financials, Health Care, etc.)
- **VAINDUSTRY** — 191 rows: VAINDUSTRYID, VAINDUSTRY. Industry taxonomy under each sector.
- **VASCALE** — 10 rows: SCALEID, SCALENAME, MULTIPLICATIONFACTOR. Key values: 7 = Million, 8 = Billion. Join from VAMETASD/VAMETACD.SCALEID to convert raw estimate values.
- **VAUNIT** — 80 rows: UNITID, UNITNAME. Unit labels (currency, %, days, units, etc.). Join from VAMETASD/VAMETACD.UNITID.
- **VASTATUS** — 9 rows: STATUSID, STATUSNAME. Key values: 1 = Active, 8 = Acquired. Join from VACOMPANY.STATUSID.
- **Safety tier:** Small (all)
<!-- /huntress:auto -->

<!-- annotations — safe to edit -->
- These tables are safe to SELECT * without filters due to their small size.
- VASCALE is frequently needed: always check SCALEID when interpreting estimate values — a MEAN of 500 means $500M if SCALEID=7 or $500B if SCALEID=8.
- VAUNIT distinguishes currency values from ratios, percentages, and counts — important for display and normalization.
<!-- /annotations -->
