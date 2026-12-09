USE EcommerceAnalytics;
GO

-- 2.5 — Duplicate Record Investigation
-- Question 1: Exact duplicate detection
-- DECIMAL(9, 0) counts cover the dataset; DECIMAL(28, 4) preserves amounts.
-- Their product is DECIMAL(38, 4), avoiding scale loss on subtraction.
;WITH exact_duplicate_groups AS
(
    SELECT
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        CONVERT(VARBINARY(200), description) AS description_key,
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country) AS country_key,
        COUNT_BIG(*) AS occurrence_count,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4)) AS line_amount
    FROM raw.retail_transactions
    GROUP BY
        CONVERT(VARBINARY(40), invoice),
        CONVERT(VARBINARY(40), stock_code),
        CONVERT(VARBINARY(200), description),
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country)
),
duplicate_metrics AS
(
    SELECT
        COUNT_BIG(*) AS distinct_business_records,
        SUM(
            CASE
                WHEN occurrence_count > 1
                THEN occurrence_count
                ELSE 0
            END
        ) AS records_belonging_to_duplicate_groups,
        SUM(
            CASE
                WHEN occurrence_count > 1
                THEN occurrence_count - 1
                ELSE 0
            END
        ) AS excess_duplicate_records,
        COUNT_BIG(CASE WHEN occurrence_count > 1 THEN 1 END)
            AS number_of_duplicate_groups,
        SUM(
            CAST(occurrence_count - 1 AS DECIMAL(9, 0))
            * CAST(line_amount AS DECIMAL(28, 4))
        ) AS excess_signed_line_amount
    FROM exact_duplicate_groups
),
baseline AS
(
    SELECT
        COUNT_BIG(*) AS total_transaction_lines
    FROM raw.retail_transactions
)
SELECT
    baseline.total_transaction_lines,
    duplicate_metrics.distinct_business_records,
    duplicate_metrics.number_of_duplicate_groups,
    duplicate_metrics.records_belonging_to_duplicate_groups,
    duplicate_metrics.excess_duplicate_records,
    CAST(
        100.0 * duplicate_metrics.excess_duplicate_records
        / NULLIF(baseline.total_transaction_lines, 0)
        AS DECIMAL(10, 4)
    ) AS excess_duplicate_percentage,
    duplicate_metrics.excess_signed_line_amount
FROM baseline
CROSS JOIN duplicate_metrics;
GO

-- ============================================================================
-- Question 2: Duplicate Frequency Distribution
-- ============================================================================
;WITH exact_duplicate_groups AS
(
    SELECT
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        CONVERT(VARBINARY(200), description) AS description_key,
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country) AS country_key,
        COUNT_BIG(*) AS occurrence_count,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4)) AS line_amount
    FROM raw.retail_transactions
    GROUP BY
        CONVERT(VARBINARY(40), invoice),
        CONVERT(VARBINARY(40), stock_code),
        CONVERT(VARBINARY(200), description),
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country)
),
frequency_distribution AS
(
    SELECT
        occurrence_count,
        COUNT_BIG(*) AS number_of_business_record_groups,
        SUM(occurrence_count) AS total_transaction_lines,
        SUM(occurrence_count - 1) AS excess_duplicate_records,
        SUM(
            CAST(occurrence_count - 1 AS DECIMAL(9, 0))
            * CAST(line_amount AS DECIMAL(28, 4))
        ) AS signed_line_amount_of_excess_records
    FROM exact_duplicate_groups
    GROUP BY occurrence_count
)
SELECT
    occurrence_count,
    number_of_business_record_groups,
    total_transaction_lines,
    excess_duplicate_records,
    signed_line_amount_of_excess_records
FROM frequency_distribution
ORDER BY occurrence_count;
GO


-- ============================================================================
-- Question 3: Within-sheet versus cross-sheet duplication
-- One row per exact business key; no join on nullable attributes.
-- Additional cross-sheet excess = combined excess minus within-sheet excess.
-- For two sheets, this equals one per shared business key, not necessarily
-- the number removed by the maximum-occurrence scenario (Question 5B).
-- Expected worksheet overlap: 1-9 December 2010, inclusive of all times.
-- ============================================================================
;WITH business_key_counts AS
(
    SELECT
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        CONVERT(VARBINARY(200), description) AS description_key,
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country) AS country_key,
        COUNT_BIG(*) AS combined_occurrence_count,
        COUNT_BIG(CASE
            WHEN CONVERT(VARBINARY(256), source_sheet)
                = CONVERT(VARBINARY(256), N'Year 2009-2010') THEN 1
        END) AS sheet_1_count,
        COUNT_BIG(CASE
            WHEN CONVERT(VARBINARY(256), source_sheet)
                = CONVERT(VARBINARY(256), N'Year 2010-2011') THEN 1
        END) AS sheet_2_count
    FROM raw.retail_transactions
    GROUP BY
        CONVERT(VARBINARY(40), invoice),
        CONVERT(VARBINARY(40), stock_code),
        CONVERT(VARBINARY(200), description),
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country)
),
group_metrics AS
(
    SELECT
        invoice_date,
        combined_occurrence_count,
        CASE WHEN sheet_1_count > 0 THEN sheet_1_count - 1
             ELSE 0 END AS within_sheet_1_excess,
        CASE WHEN sheet_2_count > 0 THEN sheet_2_count - 1
             ELSE 0 END AS within_sheet_2_excess,
        CASE WHEN sheet_1_count > 0 AND sheet_2_count > 0
             THEN CAST(1 AS BIGINT) ELSE 0 END AS is_cross_sheet,
        CASE WHEN sheet_1_count < sheet_2_count THEN sheet_1_count
             ELSE sheet_2_count END AS maximum_occurrence_removals,
        combined_occurrence_count - sheet_1_count - sheet_2_count
            AS unexpected_sheet_rows,
        CASE WHEN invoice_date >= '20101201'
                  AND invoice_date < '20101210'
             THEN 1 ELSE 0 END AS in_overlap
    FROM business_key_counts
),
scope_totals AS
(
    SELECT
        SUM(combined_occurrence_count) AS total_transaction_lines,
        SUM(within_sheet_1_excess) AS within_2009_2010_excess,
        SUM(within_sheet_2_excess) AS within_2010_2011_excess,
        SUM(is_cross_sheet) AS additional_cross_sheet_excess,
        SUM(combined_occurrence_count - 1) AS combined_excess,
        SUM(CASE WHEN is_cross_sheet = 1
                 THEN combined_occurrence_count ELSE 0 END)
            AS cross_sheet_records,
        SUM(CASE WHEN is_cross_sheet = 1 AND in_overlap = 1
                 THEN is_cross_sheet ELSE 0 END)
            AS cross_sheet_groups_inside_overlap,
        SUM(CASE WHEN is_cross_sheet = 1 AND in_overlap = 1
                 THEN combined_occurrence_count ELSE 0 END)
            AS records_inside_overlap,
        SUM(CASE WHEN is_cross_sheet = 1 AND in_overlap = 0
                 THEN is_cross_sheet ELSE 0 END)
            AS cross_sheet_groups_outside_overlap,
        SUM(CASE WHEN is_cross_sheet = 1 AND in_overlap = 0
                 THEN combined_occurrence_count ELSE 0 END)
            AS records_outside_overlap,
        MIN(CASE WHEN is_cross_sheet = 1 THEN invoice_date END)
            AS earliest_cross_sheet_match,
        MAX(CASE WHEN is_cross_sheet = 1 THEN invoice_date END)
            AS latest_cross_sheet_match,
        SUM(maximum_occurrence_removals) AS expected_scenario_b_removals,
        SUM(unexpected_sheet_rows) AS unexpected_sheet_rows
    FROM group_metrics
)
SELECT
    total_transaction_lines,
    within_2009_2010_excess,
    within_2010_2011_excess,
    additional_cross_sheet_excess,
    combined_excess,
    combined_excess - within_2009_2010_excess
        - within_2010_2011_excess - additional_cross_sheet_excess
        AS reconciliation_difference,
    cross_sheet_records,
    cross_sheet_groups_inside_overlap,
    records_inside_overlap,
    cross_sheet_groups_outside_overlap,
    records_outside_overlap,
    earliest_cross_sheet_match,
    latest_cross_sheet_match,
    expected_scenario_b_removals,
    unexpected_sheet_rows
FROM scope_totals;
GO


-- ============================================================================
-- Question 4: Duplicate identification using ROW_NUMBER()
-- ============================================================================
;WITH numbered_business_records AS
(
    SELECT
        raw_transaction_id,
        quantity,
        unit_price,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4)) AS line_amount,
        ROW_NUMBER() OVER
        (
            PARTITION BY
                CONVERT(VARBINARY(40), invoice),
                CONVERT(VARBINARY(40), stock_code),
                CONVERT(VARBINARY(200), description),
                quantity,
                invoice_date,
                unit_price,
                customer_id,
                CONVERT(VARBINARY(100), country)
            ORDER BY raw_transaction_id
        ) AS duplicate_sequence,
        COUNT_BIG(*) OVER
        (
            PARTITION BY
                CONVERT(VARBINARY(40), invoice),
                CONVERT(VARBINARY(40), stock_code),
                CONVERT(VARBINARY(200), description),
                quantity,
                invoice_date,
                unit_price,
                customer_id,
                CONVERT(VARBINARY(100), country)
        ) AS group_size
    FROM raw.retail_transactions
),
classified_records AS
(
    SELECT
        CASE
            WHEN group_size = 1 THEN N'Unique record'
            WHEN duplicate_sequence = 1 THEN N'First occurrence'
            ELSE N'Subsequent occurrence'
        END AS duplicate_classification,
        quantity,
        line_amount
    FROM numbered_business_records
)
SELECT
    duplicate_classification,
    COUNT_BIG(*) AS transaction_lines,
    SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
    SUM(line_amount) AS signed_line_amount
FROM classified_records
GROUP BY duplicate_classification
ORDER BY
    CASE duplicate_classification
        WHEN N'Unique record' THEN 1
        WHEN N'First occurrence' THEN 2
        ELSE 3
    END;
GO

-- ============================================================================
-- Question 5: Financial Impact Simulation
-- Read-only scenarios; no raw records are changed.
-- ============================================================================
;WITH business_rows AS
(
    SELECT
        raw_transaction_id,
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        CONVERT(VARBINARY(200), description) AS description_key,
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        CONVERT(VARBINARY(100), country) AS country_key,
        CONVERT(VARBINARY(256), source_sheet) AS source_sheet_key,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4)) AS line_amount
    FROM raw.retail_transactions
),
occurrence_counts AS
(
    SELECT
        *,
        COUNT_BIG(*) OVER
        (
            PARTITION BY
                invoice_key,
                stock_code_key,
                description_key,
                quantity,
                invoice_date,
                unit_price,
                customer_id,
                country_key,
                source_sheet_key
        ) AS occurrences_in_sheet,

        ROW_NUMBER() OVER
        (
            PARTITION BY
                invoice_key,
                stock_code_key,
                description_key,
                quantity,
                invoice_date,
                unit_price,
                customer_id,
                country_key
            ORDER BY raw_transaction_id
        ) AS exact_sequence
    FROM business_rows
),
scenario_sequences AS
(
    SELECT
        *,
        MAX(occurrences_in_sheet) OVER
        (
            PARTITION BY
                invoice_key,
                stock_code_key,
                description_key,
                quantity,
                invoice_date,
                unit_price,
                customer_id,
                country_key
        ) AS maximum_sheet_occurrences,

        ROW_NUMBER() OVER
        (
            PARTITION BY
                invoice_key,
                stock_code_key,
                description_key,
                quantity,
                invoice_date,
                unit_price,
                customer_id,
                country_key
            ORDER BY
                occurrences_in_sheet DESC,
                source_sheet_key,
                raw_transaction_id
        ) AS cross_sheet_sequence
    FROM occurrence_counts
),
scenario_rows AS
(
    -- Expand each row into the scenarios in which it is retained.
    SELECT
        scenarios.scenario,
        sr.invoice_key,
        sr.customer_id,
        sr.quantity,
        sr.line_amount
    FROM scenario_sequences AS sr
    CROSS APPLY
    (
        VALUES
            (N'A - Raw baseline', 1),
            (N'B - Cross-sheet deduplication',
                CASE WHEN sr.cross_sheet_sequence
                          <= sr.maximum_sheet_occurrences
                     THEN 1 ELSE 0 END),
            (N'C - Full exact deduplication',
                CASE WHEN sr.exact_sequence = 1 THEN 1 ELSE 0 END)
    ) AS scenarios(scenario, retain_row)
    WHERE scenarios.retain_row = 1
),
scenario_totals AS
(
    SELECT
        scenario,
        COUNT_BIG(*) AS retained_transaction_lines,
        COUNT(DISTINCT invoice_key)
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(line_amount) AS signed_line_amount
    FROM scenario_rows
    GROUP BY scenario
),
baseline AS
(
    SELECT
        retained_transaction_lines AS baseline_transaction_lines,
        CAST(signed_line_amount AS DECIMAL(28, 4))
            AS baseline_signed_line_amount
    FROM scenario_totals
    WHERE scenario = N'A - Raw baseline'
),
scenario_comparison AS
(
    SELECT
        scenario_totals.*,
        baseline.baseline_transaction_lines - retained_transaction_lines
            AS removed_transaction_lines,
        CAST(signed_line_amount AS DECIMAL(28, 4))
            - baseline.baseline_signed_line_amount
            AS financial_difference_from_baseline,
        baseline.baseline_signed_line_amount
    FROM scenario_totals
    CROSS JOIN baseline
)
SELECT
    scenario,
    retained_transaction_lines,
    removed_transaction_lines,
    distinct_invoices,
    distinct_known_customers,
    total_signed_quantity,
    signed_line_amount,
    financial_difference_from_baseline,
    CAST(
        100.0 * financial_difference_from_baseline
        / NULLIF(baseline_signed_line_amount, 0)
        AS DECIMAL(12, 4)
    ) AS financial_difference_pct
FROM scenario_comparison
ORDER BY
    CASE scenario
        WHEN N'A - Raw baseline' THEN 1
        WHEN N'B - Cross-sheet deduplication' THEN 2
        ELSE 3
    END;
GO
