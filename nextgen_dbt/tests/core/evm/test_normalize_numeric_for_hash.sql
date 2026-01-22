-- Test: normalize_numeric_for_hash macro produces deterministic output
--
-- This test validates that the normalize_numeric_for_hash macro:
-- 1. Produces identical output for the same logical value in different representations
-- 2. Handles edge cases (NULL, zero, very small, very large numbers)
-- 3. Prevents spurious hash changes from floating-point precision issues
--
-- The test FAILS if any row is returned (indicating a hash mismatch).
--
-- Reference: RAW_LAYER_HASHING_AND_AUDIT_ANALYSIS.md - Section 1.3

with test_cases as (
    -- Define test cases with various numeric representations
    -- Each group should produce the SAME normalized output
    select
        'standard_decimal' as test_group,
        123.456789012345678901::float as test_value,
        'Standard decimal number' as description
    union all
    select
        'standard_decimal' as test_group,
        123.456789012345678901::number(38,18) as test_value,
        'Same value as NUMBER type' as description
    union all
    select
        'very_small' as test_group,
        0.000000000000000001::float as test_value,
        'Very small number (1e-18)' as description
    union all
    select
        'very_small' as test_group,
        1e-18::float as test_value,
        'Same value in scientific notation' as description
    union all
    select
        'zero' as test_group,
        0::float as test_value,
        'Zero as float' as description
    union all
    select
        'zero' as test_group,
        0.000000000000000000::number(38,18) as test_value,
        'Zero as NUMBER' as description
    union all
    select
        'large_number' as test_group,
        12345678901234567890::float as test_value,
        'Large number as float' as description
    union all
    select
        'large_number' as test_group,
        12345678901234567890::number(38,0) as test_value,
        'Large number as NUMBER' as description
    union all
    select
        'null_value' as test_group,
        null::float as test_value,
        'NULL value' as description
    union all
    select
        'null_value' as test_group,
        null::number(38,18) as test_value,
        'NULL as NUMBER' as description
    union all
    select
        'price_realistic' as test_group,
        0.00034521::float as test_value,
        'Realistic token price (float)' as description
    union all
    select
        'price_realistic' as test_group,
        0.00034521::number(38,18) as test_value,
        'Realistic token price (NUMBER)' as description
),

normalized_values as (
    -- Apply the normalize_numeric_for_hash macro to each test value
    select
        test_group,
        test_value,
        description,
        {{ normalize_numeric_for_hash('test_value', precision=18) }} as normalized_value
    from test_cases
),

grouped_results as (
    -- Group by test_group and check that all normalized values within a group are identical
    select
        test_group,
        count(distinct normalized_value) as distinct_normalized_count,
        count(*) as total_count,
        listagg(distinct normalized_value, ' | ') within group (order by normalized_value) as normalized_values_found,
        listagg(description, ' | ') within group (order by description) as descriptions
    from normalized_values
    group by test_group
),

failures as (
    -- Find any test groups where normalized values differ (indicates macro not working correctly)
    select
        test_group,
        distinct_normalized_count,
        total_count,
        normalized_values_found,
        descriptions,
        'FAIL: Expected 1 distinct normalized value per group, got ' || distinct_normalized_count::varchar as failure_reason
    from grouped_results
    where distinct_normalized_count > 1
)

-- Return failures (test passes if no rows returned)
select * from failures
