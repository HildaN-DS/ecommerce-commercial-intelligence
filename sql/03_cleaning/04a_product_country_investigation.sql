-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 3.4a: Product and country mapping investigation
-- Database: EcommerceAnalytics (SQL Server 2019+)
-- READ-ONLY: Produces mapping evidence; does not modify permanent tables.
-- Run after Task 3.3. Review candidates before applying Task 3.4b.
-- On reruns, candidate labels remain historical proposals, not current decisions.
-- Current mapping status and version reflect the database at execution time.
-- Keep detailed investigation outputs private; descriptions may contain names.
-- ============================================================================


USE [EcommerceAnalytics];
GO

SET NOCOUNT ON;
GO

-- Preflight: confirm this is the expected post-Task-3.2/3.3 data state.
SELECT
    DB_NAME() AS [database_name],
    (SELECT COUNT_BIG(*) FROM [raw].[retail_transactions])
        AS [raw_record_count],
    (SELECT COUNT_BIG(*) FROM [clean].[retail_transactions])
        AS [clean_record_count],
    (SELECT COUNT_BIG(*) FROM [clean].[transaction_audit])
        AS [audit_record_count],
    (SELECT COUNT_BIG(*) FROM [clean].[product_mapping])
        AS [product_mapping_count],
    (SELECT COUNT_BIG(*) FROM [clean].[country_mapping])
        AS [country_mapping_count];
GO

-- ============================================================================
-- Result set 1: Product description quality
-- Valid means non-NULL and not blank after trimming ordinary whitespace.
-- Description identity/conflicts are exact binary comparisons of the original
-- value; trimming is used only to reject blank descriptions.
-- ============================================================================
;WITH valid_descriptions AS
(
    SELECT
        c.[stock_code_key],
        CONVERT(VARBINARY(200), r.[description]) AS [description_key]
    FROM [clean].[retail_transactions] AS c
    INNER JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = c.[raw_transaction_id]
    WHERE NULLIF
    (
        LTRIM
        (
            RTRIM
            (
                REPLACE
                (
                    REPLACE
                    (
                        REPLACE(r.[description], NCHAR(9), N' '),
                        NCHAR(10), N' '
                    ),
                    NCHAR(13), N' '
                )
            )
        ),
        N''
    ) IS NOT NULL
),
description_counts AS
(
    SELECT
        [stock_code_key],
        [description_key],
        COUNT_BIG(*) AS [retained_frequency]
    FROM valid_descriptions
    GROUP BY [stock_code_key], [description_key]
),
description_quality AS
(
    SELECT
        [stock_code_key],
        COUNT_BIG(*) AS [distinct_valid_description_count]
    FROM description_counts
    GROUP BY [stock_code_key]
),
quality_by_code AS
(
    SELECT
        p.[stock_code_key],
        COALESCE(q.[distinct_valid_description_count], CONVERT(BIGINT, 0))
            AS [distinct_valid_description_count]
    FROM [clean].[product_mapping] AS p
    LEFT JOIN description_quality AS q
        ON q.[stock_code_key] = p.[stock_code_key]
)
SELECT
    COUNT_BIG(*) AS [product_code_count],
    SUM
    (
        CASE WHEN [distinct_valid_description_count] = 1
             THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
    ) AS [consistent_description_codes],
    SUM
    (
        CASE WHEN [distinct_valid_description_count] > 1
             THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
    ) AS [conflicting_description_codes],
    SUM
    (
        CASE WHEN [distinct_valid_description_count] = 0
             THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
    ) AS [missing_description_codes]
FROM quality_by_code;
GO

-- ============================================================================
-- Result set 2: Exact stock-code review dataset
-- Canonical selection:
--   1. Most frequent valid description on potential_sale rows, if present.
--   2. Otherwise, most frequent valid description over all retained rows.
--   3. Frequency ties choose the smallest exact binary description key.
--
-- review_candidate is a prompt for human review, never a classification. Codes
-- not explicitly proposed in the brief remain marked for individual review.
-- ============================================================================
;WITH valid_description_source AS
(
    SELECT
        c.[stock_code_key],
        CONVERT(VARBINARY(200), r.[description]) AS [description_key],
        r.[description],
        c.[transaction_category]
    FROM [clean].[retail_transactions] AS c
    INNER JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = c.[raw_transaction_id]
    WHERE NULLIF
    (
        LTRIM
        (
            RTRIM
            (
                REPLACE
                (
                    REPLACE
                    (
                        REPLACE(r.[description], NCHAR(9), N' '),
                        NCHAR(10), N' '
                    ),
                    NCHAR(13), N' '
                )
            )
        ),
        N''
    ) IS NOT NULL
),
description_frequencies AS
(
    SELECT
        [stock_code_key],
        [description_key],
        MIN([description] COLLATE Latin1_General_100_BIN2)
            AS [description],
        SUM
        (
            CASE WHEN [transaction_category] = 'potential_sale'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ) AS [potential_sale_frequency],
        COUNT_BIG(*) AS [retained_frequency]
    FROM valid_description_source
    GROUP BY [stock_code_key], [description_key]
),
ranked_descriptions AS
(
    SELECT
        *,
        ROW_NUMBER() OVER
        (
            PARTITION BY [stock_code_key]
            ORDER BY
                CASE WHEN [potential_sale_frequency] > 0 THEN 1 ELSE 0 END DESC,
                CASE
                    WHEN [potential_sale_frequency] > 0
                    THEN [potential_sale_frequency]
                    ELSE [retained_frequency]
                END DESC,
                [description_key]
        ) AS [description_rank]
    FROM description_frequencies
),
canonical_descriptions AS
(
    SELECT
        [stock_code_key],
        [description] AS [canonical_description],
        CASE
            WHEN [potential_sale_frequency] > 0
                THEN N'potential_sale'
            ELSE N'all_retained_fallback'
        END AS [canonical_description_basis],
        [potential_sale_frequency] AS [canonical_potential_sale_frequency],
        [retained_frequency] AS [canonical_retained_frequency]
    FROM ranked_descriptions
    WHERE [description_rank] = 1
),
description_quality AS
(
    SELECT
        [stock_code_key],
        COUNT_BIG(*) AS [distinct_valid_description_count]
    FROM description_frequencies
    GROUP BY [stock_code_key]
),
product_activity AS
(
    SELECT
        [stock_code_key],
        COUNT_BIG(*) AS [record_count],
        COUNT(DISTINCT [invoice_key]) AS [distinct_invoices],
        SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
        SUM([signed_line_amount]) AS [signed_amount]
    FROM [clean].[retail_transactions]
    GROUP BY [stock_code_key]
)
SELECT
    p.[stock_code],
    p.[stock_code_key],
    cd.[canonical_description],
    COALESCE(dq.[distinct_valid_description_count], CONVERT(BIGINT, 0))
        AS [distinct_valid_description_count],
    CASE
        WHEN dq.[stock_code_key] IS NULL THEN CONVERT(BIT, 0)
        WHEN dq.[distinct_valid_description_count] > 1 THEN CONVERT(BIT, 1)
        ELSE CONVERT(BIT, 0)
    END AS [has_description_conflict],
    cd.[canonical_description_basis],
    cd.[canonical_potential_sale_frequency],
    cd.[canonical_retained_frequency],
    COALESCE(pa.[record_count], CONVERT(BIGINT, 0)) AS [record_count],
    COALESCE(pa.[distinct_invoices], 0) AS [distinct_invoices],
    COALESCE(pa.[signed_quantity], CONVERT(BIGINT, 0)) AS [signed_quantity],
    COALESCE(pa.[signed_amount], CONVERT(DECIMAL(38,4), 0)) AS [signed_amount],
    CASE
        WHEN p.[stock_code_key] IN
        (
            CONVERT(VARBINARY(40), N'DOT'),
            CONVERT(VARBINARY(40), N'POST')
        ) THEN N'candidate_postage'
        WHEN p.[stock_code_key] IN
        (
            CONVERT(VARBINARY(40), N'AMAZONFEE'),
            CONVERT(VARBINARY(40), N'BANK CHARGES')
        ) THEN N'candidate_fee'
        WHEN p.[stock_code_key] = CONVERT(VARBINARY(40), N'D')
            THEN N'candidate_discount'
        WHEN p.[stock_code_key] = CONVERT(VARBINARY(40), N'B')
            THEN N'candidate_bad_debt'
        WHEN p.[stock_code_key] = CONVERT(VARBINARY(40), N'S')
            THEN N'candidate_sample'
        WHEN CONVERT(VARBINARY(40), LEFT(p.[stock_code], 10))
             = CONVERT(VARBINARY(40), N'gift_0001_')
            THEN N'candidate_voucher'
        WHEN p.[stock_code_key] IN
        (
            CONVERT(VARBINARY(40), N'M'),
            CONVERT(VARBINARY(40), N'm'),
            CONVERT(VARBINARY(40), N'CRUK'),
            CONVERT(VARBINARY(40), N'ADJUST'),
            CONVERT(VARBINARY(40), N'GIFT')
        ) THEN N'manual_review_required'
        ELSE N'manual_review_required'
    END AS [review_candidate],
    p.[mapping_status] AS [current_mapping_status],
    p.[mapping_version] AS [current_mapping_version]
FROM [clean].[product_mapping] AS p
LEFT JOIN canonical_descriptions AS cd
    ON cd.[stock_code_key] = p.[stock_code_key]
LEFT JOIN description_quality AS dq
    ON dq.[stock_code_key] = p.[stock_code_key]
LEFT JOIN product_activity AS pa
    ON pa.[stock_code_key] = p.[stock_code_key]
ORDER BY p.[stock_code_key];
GO

-- ============================================================================
-- Result set 3: All exact source-country values and retained activity
-- Only mappings explicitly proposed in the task brief are suggested here.
-- Unlisted values remain NULL for analyst review; source labels are preserved.
-- ============================================================================
SELECT
    m.[source_country],
    m.[source_country_key],
    m.[standard_country] AS [current_standard_country],
    m.[standard_region] AS [current_standard_region],
    CASE
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'United Kingdom')
            THEN N'United Kingdom'
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'EIRE')
            THEN N'Ireland'
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'USA')
            THEN N'United States'
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'RSA')
            THEN N'South Africa'
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'Australia')
            THEN N'Australia'
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'Unspecified')
            THEN N'Unknown'
        WHEN m.[source_country_key]
            = CONVERT(VARBINARY(100), N'European Community')
            THEN N'European Community'
        ELSE NULL
    END AS [proposed_standard_country],
    CASE
        WHEN m.[source_country_key] IN
        (
            CONVERT(VARBINARY(100), N'United Kingdom'),
            CONVERT(VARBINARY(100), N'EIRE'),
            CONVERT(VARBINARY(100), N'European Community')
        ) THEN N'Europe'
        WHEN m.[source_country_key] = CONVERT(VARBINARY(100), N'USA')
            THEN N'North America'
        WHEN m.[source_country_key] = CONVERT(VARBINARY(100), N'RSA')
            THEN N'Africa'
        WHEN m.[source_country_key] = CONVERT(VARBINARY(100), N'Australia')
            THEN N'Oceania'
        WHEN m.[source_country_key] = CONVERT(VARBINARY(100), N'Unspecified')
            THEN N'Unknown'
        ELSE NULL
    END AS [proposed_region],
    CASE
        WHEN m.[source_country_key] IN
        (
            CONVERT(VARBINARY(100), N'United Kingdom'),
            CONVERT(VARBINARY(100), N'EIRE'),
            CONVERT(VARBINARY(100), N'USA'),
            CONVERT(VARBINARY(100), N'RSA'),
            CONVERT(VARBINARY(100), N'Australia'),
            CONVERT(VARBINARY(100), N'Unspecified'),
            CONVERT(VARBINARY(100), N'European Community')
        ) THEN N'Review the brief proposal'
        ELSE N'Analyst review required; retain source value meanwhile'
    END AS [review_action],
    COUNT_BIG(*) OVER () AS [total_country_mapping_values],
    COUNT_BIG(c.[raw_transaction_id]) AS [retained_record_count],
    COUNT(DISTINCT c.[invoice_key]) AS [distinct_invoices],
    COALESCE(SUM(CONVERT(BIGINT, c.[quantity])), CONVERT(BIGINT, 0))
        AS [signed_quantity],
    COALESCE(SUM(c.[signed_line_amount]), CONVERT(DECIMAL(38,4), 0))
        AS [signed_amount],
    m.[mapping_status] AS [current_mapping_status],
    m.[mapping_version] AS [current_mapping_version]
FROM [clean].[country_mapping] AS m
LEFT JOIN [clean].[retail_transactions] AS c
    ON c.[source_country_key] = m.[source_country_key]
GROUP BY
    m.[source_country_key],
    m.[source_country],
    m.[standard_country],
    m.[standard_region],
    m.[mapping_status],
    m.[mapping_version]
ORDER BY m.[source_country_key];
GO
