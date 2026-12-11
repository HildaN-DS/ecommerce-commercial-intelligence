-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 3.5, Stages 1-3: Invoice formats, proposed eligibility and exclusions
-- Database: EcommerceAnalytics (SQL Server 2019+)
-- Investigation only: writes to session-local temporary tables, never to
-- permanent tables. Run the whole script in one session.
-- Invoice format alone is not proof of a legitimate sale.
-- Existing transaction categories and approved mapping rules are preserved.
-- ============================================================================
USE [EcommerceAnalytics];
GO
SET NOCOUNT ON;

DROP TABLE IF EXISTS #EligibilityInvestigation;
DROP TABLE IF EXISTS #EligibilityExclusions;

-- Materialise the shared investigation dataset once. Exact binary keys keep
-- joins one-to-one; LEFT JOIN preserves rows with unavailable mappings so they
-- fail eligibility rather than disappearing from reconciliation totals.
;WITH invoice_formats AS
(
    SELECT
        c.[raw_transaction_id],
        c.[invoice],
        c.[invoice_key],
        c.[stock_code],
        c.[stock_code_key],
        c.[source_country_key],
        c.[customer_id],
        c.[transaction_category],
        c.[quantity],
        c.[unit_price],
        c.[signed_line_amount],
        c.[product_mapping_version],
        c.[country_mapping_version],
        CASE
            WHEN DATALENGTH(c.[invoice]) > 0
             AND PATINDEX(N'%[^0-9]%',
                 (c.[invoice] + N'0') COLLATE Latin1_General_100_BIN2) = 0
                THEN N'Numeric-only'
            WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
             AND DATALENGTH(c.[invoice]) > 2
             AND PATINDEX(N'%[^0-9]%',
                 (SUBSTRING(c.[invoice], 2, 20) + N'0')
                     COLLATE Latin1_General_100_BIN2) = 0
                THEN N'Uppercase C followed by digits'
            ELSE N'Other'
        END AS [invoice_format]
    FROM [clean].[retail_transactions] AS c
),
mapping_assessment AS
(
    SELECT
        i.[raw_transaction_id],
        i.[invoice],
        i.[invoice_key],
        i.[stock_code],
        i.[customer_id],
        i.[transaction_category],
        i.[quantity],
        i.[unit_price],
        i.[signed_line_amount],
        i.[invoice_format],
        p.[product_category],
        p.[is_merchandise],
        p.[mapping_status],
        CASE
            WHEN CONVERT(VARBINARY(24), p.[mapping_status])
                 = CONVERT(VARBINARY(24), N'reviewed')
             AND p.[is_merchandise] = 1
                THEN CONVERT(BIT, 1) ELSE CONVERT(BIT, 0)
        END AS [is_reviewed_merchandise],
        CASE
            WHEN CONVERT(VARBINARY(24), c.[mapping_status])
                 = CONVERT(VARBINARY(24), N'reviewed')
                THEN CONVERT(BIT, 1) ELSE CONVERT(BIT, 0)
        END AS [is_country_mapping_reviewed],
        CASE
            WHEN CONVERT(VARBINARY(20), i.[product_mapping_version])
                 = CONVERT(VARBINARY(20), p.[mapping_version])
             AND CONVERT(VARBINARY(20), i.[country_mapping_version])
                 = CONVERT(VARBINARY(20), c.[mapping_version])
                THEN CONVERT(BIT, 1) ELSE CONVERT(BIT, 0)
        END AS [mapping_versions_match]
    FROM invoice_formats AS i
    LEFT JOIN [clean].[product_mapping] AS p
        ON p.[stock_code_key] = i.[stock_code_key]
    LEFT JOIN [clean].[country_mapping] AS c
        ON c.[source_country_key] = i.[source_country_key]
),
mapping_gate AS
(
    SELECT
        m.*,
        CONVERT(BIT, CASE WHEN [is_reviewed_merchandise] = 1
                           AND [is_country_mapping_reviewed] = 1
                           AND [mapping_versions_match] = 1
                          THEN 1 ELSE 0 END) AS [passes_mapping_gate]
    FROM mapping_assessment AS m
),
financial_flags AS
(
    SELECT
        m.*,
        CONVERT(BIT, CASE WHEN [passes_mapping_gate] = 1
                           AND [invoice_format] = N'Numeric-only'
                           AND CONVERT(VARBINARY(40), [transaction_category])
                               = CONVERT(VARBINARY(40), 'potential_sale')
                          THEN 1 ELSE 0 END) AS [proposed_sales_eligible],
        CONVERT(BIT, CASE WHEN [passes_mapping_gate] = 1
                           AND [invoice_format] = N'Uppercase C followed by digits'
                           AND CONVERT(VARBINARY(40), [transaction_category])
                               = CONVERT(VARBINARY(40), 'potential_cancellation')
                          THEN 1 ELSE 0 END) AS [proposed_cancellation_eligible]
    FROM mapping_gate AS m
)
-- Customer eligibility is derived from the sales flag, not a second copy of
-- the sales rule. Outliers and partial periods are not excluded here.
SELECT
    f.[raw_transaction_id],
    f.[invoice],
    f.[invoice_key],
    f.[stock_code],
    f.[customer_id],
    f.[transaction_category],
    f.[quantity],
    f.[unit_price],
    f.[signed_line_amount],
    f.[invoice_format],
    f.[product_category],
    f.[is_merchandise],
    f.[mapping_status],
    f.[is_reviewed_merchandise],
    f.[is_country_mapping_reviewed],
    f.[mapping_versions_match],
    f.[proposed_sales_eligible],
    f.[proposed_cancellation_eligible],
    CONVERT(BIT, CASE WHEN f.[proposed_sales_eligible] = 1
                       AND f.[customer_id] IS NOT NULL
                      THEN 1 ELSE 0 END) AS [proposed_customer_kpi_eligible]
INTO #EligibilityInvestigation
FROM financial_flags AS f;

-- ============================================================================
-- Result set 1: Activity by exact invoice format and transaction category
-- ============================================================================
SELECT
    [invoice_format],
    [transaction_category] COLLATE Latin1_General_100_BIN2
        AS [transaction_category],
    COUNT(DISTINCT [invoice_key]) AS [distinct_invoices],
    COUNT_BIG(*) AS [record_count],
    COUNT(DISTINCT [customer_id]) AS [distinct_known_customers],
    SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
    SUM([signed_line_amount]) AS [signed_amount]
FROM #EligibilityInvestigation
GROUP BY
    [invoice_format],
    [transaction_category] COLLATE Latin1_General_100_BIN2
ORDER BY
    CASE [invoice_format]
        WHEN N'Numeric-only' THEN 1
        WHEN N'Uppercase C followed by digits' THEN 2
        ELSE 3
    END,
    [transaction_category] COLLATE Latin1_General_100_BIN2;

-- ============================================================================
-- Result set 2: Invoice-level review of the Other format
-- ============================================================================
SELECT
    MAX([invoice] COLLATE Latin1_General_100_BIN2) AS [invoice],
    [invoice_key],
    DATALENGTH(MAX([invoice])) / 2 AS [invoice_length_characters],
    UNICODE(LEFT(MAX([invoice]), 1)) AS [first_character_codepoint],
    PATINDEX
    (
        N'%[^0-9]%',
        (MAX([invoice]) + N'0') COLLATE Latin1_General_100_BIN2
    ) AS [first_non_digit_position],
    [transaction_category] COLLATE Latin1_General_100_BIN2
        AS [transaction_category],
    COUNT_BIG(*) AS [record_count],
    COUNT(DISTINCT [customer_id]) AS [distinct_known_customers],
    SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
    SUM([signed_line_amount]) AS [signed_amount]
FROM #EligibilityInvestigation
WHERE [invoice_format] = N'Other'
GROUP BY
    [invoice_key],
    [transaction_category] COLLATE Latin1_General_100_BIN2
ORDER BY
    [invoice_key],
    [transaction_category] COLLATE Latin1_General_100_BIN2;

-- ============================================================================
-- Result set 3: A-prefixed invoice investigation and source description
-- ============================================================================
SELECT
    i.[invoice],
    i.[stock_code],
    r.[description] AS [source_description],
    i.[product_category],
    i.[mapping_status],
    i.[transaction_category],
    i.[quantity],
    i.[unit_price],
    i.[signed_line_amount]
FROM #EligibilityInvestigation AS i
INNER JOIN [raw].[retail_transactions] AS r
    ON r.[raw_transaction_id] = i.[raw_transaction_id]
WHERE UNICODE(LEFT(i.[invoice], 1)) = 65
ORDER BY i.[invoice_key];

-- ============================================================================
-- Result set 4: Proposed eligibility combinations
-- ============================================================================
SELECT
    [proposed_sales_eligible],
    [proposed_cancellation_eligible],
    [proposed_customer_kpi_eligible],
    COUNT_BIG(*) AS [transaction_count],
    COUNT(DISTINCT [invoice_key]) AS [distinct_invoices],
    COUNT(DISTINCT [customer_id]) AS [distinct_known_customers],
    SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
    SUM([signed_line_amount]) AS [signed_amount]
FROM #EligibilityInvestigation
GROUP BY
    [proposed_sales_eligible],
    [proposed_cancellation_eligible],
    [proposed_customer_kpi_eligible]
ORDER BY
    [proposed_sales_eligible] DESC,
    [proposed_cancellation_eligible] DESC,
    [proposed_customer_kpi_eligible] DESC;

-- ============================================================================
-- Result set 5: Acceptance checks and eligibility invariants
-- ============================================================================
;WITH acceptance_totals AS
(
    SELECT
        COUNT_BIG(*) AS [total_classified_records],
        SUM(CONVERT(BIGINT, [quantity])) AS [total_signed_quantity],
        SUM([signed_line_amount]) AS [total_signed_amount],
        SUM(CONVERT(BIGINT, CASE WHEN [proposed_sales_eligible] = 1
                                 AND [proposed_cancellation_eligible] = 1
                                THEN 1 ELSE 0 END))
            AS [simultaneously_sales_and_cancellation_eligible],
        SUM(CONVERT(BIGINT, CASE WHEN [proposed_customer_kpi_eligible] = 1
                                 AND [proposed_sales_eligible] = 0
                                THEN 1 ELSE 0 END))
            AS [customer_eligible_without_sales_eligibility],
        SUM(CONVERT(BIGINT, CASE WHEN [proposed_customer_kpi_eligible] = 1
                                 AND [customer_id] IS NULL
                                THEN 1 ELSE 0 END))
            AS [customer_eligible_without_customer_id]
    FROM #EligibilityInvestigation
)
SELECT
    a.*,
    CASE WHEN a.[total_classified_records] = 1044848
          AND a.[total_signed_quantity] = 10441844
          AND a.[total_signed_amount] = CONVERT(DECIMAL(19,4), 18909762.1180)
         THEN N'PASS' ELSE N'FAIL' END AS [totals_check],
    CASE WHEN a.[simultaneously_sales_and_cancellation_eligible] = 0
         THEN N'PASS' ELSE N'FAIL' END
        AS [mutually_exclusive_sales_cancellation_check],
    CASE WHEN a.[customer_eligible_without_sales_eligibility] = 0
         THEN N'PASS' ELSE N'FAIL' END AS [customer_kpi_requires_sales_check],
    CASE WHEN a.[customer_eligible_without_customer_id] = 0
         THEN N'PASS' ELSE N'FAIL' END AS [customer_kpi_requires_known_customer_check]
FROM acceptance_totals AS a;

-- ============================================================================
-- Result set 6: Primary reason for each commercially ineligible transaction
-- Sales and cancellation eligibility are the commercial gates; missing a
-- customer ID only excludes the customer KPI, not the underlying transaction.
-- ============================================================================
;WITH exclusion_assessment AS
(
    SELECT
        i.[raw_transaction_id],
        i.[invoice_key],
        i.[customer_id],
        i.[quantity],
        i.[signed_line_amount],
        CASE
            WHEN i.[mapping_versions_match] = 0
                THEN N'Missing or mismatched product/country mapping versions'
            WHEN i.[is_country_mapping_reviewed] = 0
                THEN N'Unreviewed country mapping'
            WHEN CONVERT(VARBINARY(24), i.[mapping_status]) IN
                 (
                     CONVERT(VARBINARY(24), N'unresolved'),
                     CONVERT(VARBINARY(24), N'unreviewed')
                 )
                THEN N'Unresolved or unreviewed product mapping'
            WHEN CONVERT(VARBINARY(24), i.[mapping_status])
                     = CONVERT(VARBINARY(24), N'reviewed')
             AND i.[is_merchandise] = 0
                THEN N'Non-merchandise product'
            WHEN i.[invoice_format] = N'Other'
                THEN N'Invalid invoice format'
            WHEN
                (
                    i.[invoice_format] = N'Numeric-only'
                    AND CONVERT(VARBINARY(40), i.[transaction_category])
                        <> CONVERT(VARBINARY(40), 'potential_sale')
                )
                OR
                (
                    i.[invoice_format] = N'Uppercase C followed by digits'
                    AND CONVERT(VARBINARY(40), i.[transaction_category])
                        <> CONVERT(VARBINARY(40), 'potential_cancellation')
                )
                THEN N'Ineligible transaction category'
            ELSE N'Other unexplained exclusion'
        END AS [exclusion_reason]
    FROM #EligibilityInvestigation AS i
    WHERE i.[proposed_sales_eligible] = 0
      AND i.[proposed_cancellation_eligible] = 0
)
SELECT
    [raw_transaction_id],
    [invoice_key],
    [customer_id],
    [quantity],
    [signed_line_amount],
    [exclusion_reason]
INTO #EligibilityExclusions
FROM exclusion_assessment;

;WITH exclusion_reason_names AS
(
    SELECT [sort_order], [exclusion_reason]
    FROM
    (
        VALUES
            (1, N'Missing or mismatched product/country mapping versions'),
            (2, N'Unreviewed country mapping'),
            (3, N'Unresolved or unreviewed product mapping'),
            (4, N'Non-merchandise product'),
            (5, N'Invalid invoice format'),
            (6, N'Ineligible transaction category'),
            (7, N'Other unexplained exclusion')
    ) AS reasons([sort_order], [exclusion_reason])
),
exclusion_totals AS
(
    SELECT
        [exclusion_reason],
        COUNT_BIG(*) AS [transaction_count],
        COUNT(DISTINCT [invoice_key]) AS [distinct_invoices],
        COUNT(DISTINCT [customer_id]) AS [distinct_known_customers],
        SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
        SUM([signed_line_amount]) AS [signed_amount]
    FROM #EligibilityExclusions
    GROUP BY [exclusion_reason]
),
exclusion_summary AS
(
    SELECT
        n.[sort_order],
        n.[exclusion_reason],
        COALESCE(t.[transaction_count], CONVERT(BIGINT, 0))
            AS [transaction_count],
        COALESCE(t.[distinct_invoices], 0) AS [distinct_invoices],
        COALESCE(t.[distinct_known_customers], 0)
            AS [distinct_known_customers],
        COALESCE(t.[signed_quantity], CONVERT(BIGINT, 0))
            AS [signed_quantity],
        COALESCE(t.[signed_amount], CONVERT(DECIMAL(38,4), 0))
            AS [signed_amount]
    FROM exclusion_reason_names AS n
    LEFT JOIN exclusion_totals AS t
        ON t.[exclusion_reason] = n.[exclusion_reason]
)
SELECT
    [exclusion_reason],
    [transaction_count],
    [distinct_invoices],
    [distinct_known_customers],
    [signed_quantity],
    [signed_amount],
    CONVERT
    (
        DECIMAL(9,4),
        100.0 * [transaction_count]
            / NULLIF(SUM([transaction_count]) OVER (), 0)
    ) AS [percentage_of_ineligible_records]
FROM exclusion_summary
ORDER BY [sort_order];

-- ============================================================================
-- Result set 7: Exclusion reconciliation to the supplied acceptance criteria
-- ============================================================================
-- Reuse computed control totals rather than repeating the aggregate expressions.
-- The script is read-only with respect to permanent tables by construction;
-- do not report a fabricated runtime count of permanent-table modifications.
;WITH exclusion_controls AS
(
    SELECT
        COUNT_BIG(*) AS [ineligible_transaction_records],
        COUNT_BIG(DISTINCT [raw_transaction_id]) AS [distinct_excluded_records],
        COALESCE(SUM(CONVERT(BIGINT, [quantity])), CONVERT(BIGINT, 0))
            AS [signed_quantity],
        COALESCE(SUM([signed_line_amount]), CONVERT(DECIMAL(38,4), 0))
            AS [signed_amount],
        COALESCE(SUM(CONVERT(BIGINT, CASE
            WHEN [exclusion_reason] = N'Other unexplained exclusion' THEN 1
            ELSE 0 END)), CONVERT(BIGINT, 0)) AS [unexplained_exclusions]
    FROM #EligibilityExclusions
)
SELECT
    e.[ineligible_transaction_records],
    e.[signed_quantity],
    e.[signed_amount],
    e.[unexplained_exclusions],
    e.[distinct_excluded_records],
    CASE WHEN e.[ineligible_transaction_records] = 11884
          AND e.[signed_quantity] = -310152
          AND e.[signed_amount] = CONVERT(DECIMAL(19,4), -70161.3490)
         THEN N'PASS' ELSE N'FAIL' END AS [exclusion_totals_check],
    CASE WHEN e.[unexplained_exclusions] = 0
         THEN N'PASS' ELSE N'FAIL' END AS [unexplained_exclusions_check],
    CASE WHEN e.[ineligible_transaction_records] = e.[distinct_excluded_records]
         THEN N'PASS' ELSE N'FAIL' END AS [one_primary_reason_per_record_check]
FROM exclusion_controls AS e;

DROP TABLE IF EXISTS #EligibilityExclusions;
DROP TABLE IF EXISTS #EligibilityInvestigation;
GO
