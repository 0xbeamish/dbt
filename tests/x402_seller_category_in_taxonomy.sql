-- Fails if dim_x402_sellers contains a category not present in the
-- dim_x402_seller_taxonomy seed. This is the build-time guarantee that
-- replaces the literal-list `accepted_values` we cannot use here (the
-- repo's accepted_values syntax does not support `to: ref(...)`).
--
-- If this test fails, decide:
--   * Add the new category to dim_x402_seller_taxonomy.csv (legitimate
--     new category), OR
--   * Override the offending wallets via dim_x402_manual_seller_labels.csv
--     to a known-good category, OR
--   * Investigate the LLM prompt for taxonomy drift.

SELECT
    s.category
    , COUNT(*) AS bad_rows
FROM {{ ref('dim_x402_sellers') }} s
LEFT JOIN {{ ref('dim_x402_seller_taxonomy') }} t
    ON s.category = t.category
WHERE t.category IS NULL
GROUP BY 1
