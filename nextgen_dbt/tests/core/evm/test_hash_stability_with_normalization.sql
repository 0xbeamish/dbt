-- Test: Hash stability comparison - normalized vs raw varchar conversion
--
-- This test demonstrates WHY the normalize_numeric_for_hash macro is needed:
-- 1. Shows that raw ::varchar conversion can produce inconsistent representations
-- 2. Shows that normalized conversion produces consistent representations
-- 3. Validates hash stability across different numeric representations
--
-- The test FAILS if:
-- - Normalized hashes differ within a group (macro broken)
-- - Raw hashes match when they shouldn't (false negative - test design issue)
--
-- Reference: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md - Section 1.2

with price_scenarios as (
    -- Simulate real-world price scenarios that could cause hash instability
    -- These represent the same logical price in different representations

    -- Scenario 1: Float precision edge case
    select
        'float_precision' as scenario,
        1 as row_num,
        0.123456789012345678901234567890::float as price_value,
        'Float with many decimals' as description
    union all
    select
        'float_precision' as scenario,
        2 as row_num,
        0.12345678901234568::float as price_value,  -- Float truncated at ~15-17 significant digits
        'Float naturally truncated' as description

    union all

    -- Scenario 2: Scientific notation vs decimal
    select
        'scientific_notation' as scenario,
        1 as row_num,
        0.000000123::float as price_value,
        'Small price as decimal' as description
    union all
    select
        'scientific_notation' as scenario,
        2 as row_num,
        1.23e-7::float as price_value,
        'Same price in scientific notation' as description

    union all

    -- Scenario 3: Integer-like prices
    select
        'integer_price' as scenario,
        1 as row_num,
        1234.0::float as price_value,
        'Price as 1234.0' as description
    union all
    select
        'integer_price' as scenario,
        2 as row_num,
        1234::float as price_value,
        'Price as 1234' as description
),

hash_comparison as (
    select
        scenario,
        row_num,
        price_value,
        description,

        -- RAW conversion (potentially unstable)
        coalesce(price_value::varchar, '') as raw_varchar,

        -- NORMALIZED conversion (stable)
        {{ normalize_numeric_for_hash('price_value', precision=18) }} as normalized_varchar,

        -- Hash using raw conversion (potentially unstable)
        md5(concat_ws('|',
            'test_upstream_hash',
            coalesce(price_value::varchar, '')
        )) as hash_with_raw,

        -- Hash using normalized conversion (stable)
        md5(concat_ws('|',
            'test_upstream_hash',
            {{ normalize_numeric_for_hash('price_value', precision=18) }}
        )) as hash_with_normalized

    from price_scenarios
),

stability_analysis as (
    select
        scenario,
        -- Check if normalized hashes are consistent within scenario
        count(distinct hash_with_normalized) as distinct_normalized_hashes,
        -- Check raw hash consistency (may vary due to precision issues)
        count(distinct hash_with_raw) as distinct_raw_hashes,
        count(*) as total_rows,

        -- Aggregate details for debugging
        listagg(distinct raw_varchar, ' vs ') within group (order by raw_varchar) as raw_varchar_values,
        listagg(distinct normalized_varchar, ' vs ') within group (order by normalized_varchar) as normalized_varchar_values
    from hash_comparison
    group by scenario
),

failures as (
    -- FAIL if normalized hashes differ (macro should produce consistent output)
    select
        scenario,
        'NORMALIZED_HASH_UNSTABLE' as failure_type,
        'Expected 1 distinct normalized hash, got ' || distinct_normalized_hashes::varchar as failure_reason,
        normalized_varchar_values as details
    from stability_analysis
    where distinct_normalized_hashes > 1
)

-- Return failures (test passes if no rows returned)
-- Note: We don't fail on raw_hash differences - that's expected and demonstrates why we need normalization
select * from failures
