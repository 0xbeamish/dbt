{% macro dei_fye_normalized(dei_col='dei.dei_fiscal_year_end', metadata_col='fm.fiscal_year_end', round_short_month_days=false) %}
{#-
    Normalize DEI CurrentFiscalYearEndDate ('--MM-DD' format) to a 2-digit
    fiscal-year-end month string ('01'-'12'). Falls back to the first 2 chars
    of the filing-metadata fiscal_year_end column (MMDD format, e.g. '1231').

    Collapses 52/53-week variance (e.g. AAPL --09-24 / --09-25 / --09-28 → '09').

    Args:
        dei_col: SQL expression for the DEI fiscal_year_end column. The default
            assumes the caller aliases their DEI table as `dei`; override this
            string if using a different alias.
        metadata_col: SQL expression for the filing-metadata fiscal_year_end fallback.
        round_short_month_days: When true, day <= 7 rolls back to the previous
            month — applied UNIVERSALLY across all 12 months, not just the
            Dec/Jan boundary. Designed for 52/53-week filers whose year-end
            lands in the early days of the next month (e.g. TRMB --01-03 → '12'
            prevents false regime changes at Dec/Jan; a fiscal-March filer
            with --03-04 would similarly map to '02').
            Carries an implicit assumption: no non-52/53-week filer has an FYE
            in days 1-7 of any month. Without that assumption, the rule would
            silently misclassify e.g. a real --03-03 filer as February-FYE.

    Usage:
        {{ dei_fye_normalized(round_short_month_days=true) }} as fiscal_year_end
-#}
    coalesce(
        case
            when {{ dei_col }} regexp '^--[0-9]{2}-[0-9]{2}$'
            then
            {%- if round_short_month_days %}
                case
                    {# -- Day <= 7: round to previous month (52/53-week bleed) -- #}
                    when try_cast(substr({{ dei_col }}, 6, 2) as integer) <= 7
                    then lpad(mod(try_cast(substr({{ dei_col }}, 3, 2) as integer) - 2 + 12, 12) + 1, 2, '0')
                    else substr({{ dei_col }}, 3, 2)
                end
            {%- else %}
                substr({{ dei_col }}, 3, 2)
            {%- endif %}
        end,
        {# -- metadata fiscal_year_end is MMDD format (e.g. '1231') -- #}
        left({{ metadata_col }}, 2)
    )
{% endmacro %}
