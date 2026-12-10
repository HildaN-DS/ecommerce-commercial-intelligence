-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Purpose: Apply Scenario B cross-sheet deduplication atomically
-- Database: EcommerceAnalytics (SQL Server 2019+)
--
-- Learning map:
--   A. Seed exact product and country keys without overwriting mappings.
--   B. Count exact groups and per-worksheet multiplicities with window functions.
--   C. Keep every occurrence from the most frequent worksheet; break ties by
--      exact worksheet bytes, then pair excluded rows to retained rows.
--   D. Load retained transactions, then their audit dispositions.
--   E. Reconcile counts, quantities, amounts, lineage and source attributes.
--
-- This is a guarded, one-time clean-layer load. It never truncates or deletes
-- existing clean data. A failed validation rolls back this entire run.
-- ============================================================================

USE [EcommerceAnalytics];
GO

-- Require a standalone transaction; never roll back a caller's transaction.
-- Keep the guard and the load in the same batch so RETURN stops the load.
IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR(
        N'An existing transaction is active. Run this script in a new session.',
        16, 1
    );
    RETURN;
END;

SET IMPLICIT_TRANSACTIONS OFF;
SET NOCOUNT ON;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;

BEGIN TRY
    BEGIN TRANSACTION;

    -- ------------------------------------------------------------------------
    -- Run guard: serialize concurrent executions and reject wrong/used targets.
    -- The transaction-owned application lock is released on commit/rollback.
    -- ------------------------------------------------------------------------
    DECLARE @ApplicationLockResult INT;
    EXEC @ApplicationLockResult = sys.sp_getapplock
        @Resource = N'clean.cross_sheet_deduplication',
        @LockMode = N'Exclusive',
        @LockOwner = N'Transaction',
        @LockTimeout = 0;

    IF @ApplicationLockResult < 0
    BEGIN
        ;THROW 51000, N'Another Scenario B load is already running.', 1;
    END;

    IF DB_NAME() <> N'EcommerceAnalytics'
    BEGIN
        ;THROW 51001, N'Run this script in EcommerceAnalytics.', 1;
    END;

    IF OBJECT_ID(N'raw.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.product_mapping', N'U') IS NULL
       OR OBJECT_ID(N'clean.country_mapping', N'U') IS NULL
       OR OBJECT_ID(N'clean.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.transaction_audit', N'U') IS NULL
    BEGIN
        ;THROW 51002, N'Required raw or clean tables are missing. Run the setup and clean-table DDL first.', 1;
    END;

    IF EXISTS (SELECT 1 FROM [clean].[retail_transactions])
       OR EXISTS (SELECT 1 FROM [clean].[transaction_audit])
    BEGIN
        ;THROW 51003, N'Clean transactions or audit rows already exist. This guarded load will not overwrite them.', 1;
    END;

    DECLARE @ExpectedRawLines BIGINT = 1067371;
    DECLARE @ExpectedProductCodes BIGINT = 5305;
    DECLARE @ExpectedCountries BIGINT = 43;
    DECLARE @ExpectedRetainedLines BIGINT = 1044848;
    DECLARE @ExpectedExcludedLines BIGINT = 22523;
    DECLARE @ExpectedRetainedQuantity BIGINT = 10441844;
    DECLARE @ExpectedExcludedQuantity BIGINT = 166648;
    DECLARE @ExpectedDistinctInvoices BIGINT = 53628;
    DECLARE @ExpectedKnownCustomers BIGINT = 5942;
    DECLARE @ExpectedRetainedAmount DECIMAL(38,4) = 18909762.1180;
    DECLARE @ExpectedExcludedAmount DECIMAL(38,4) = 377488.4500;
    DECLARE @CleaningRuleVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @ProductMappingVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @CountryMappingVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @RawLineCount BIGINT;
    DECLARE @WorksheetCount BIGINT;

    SELECT @RawLineCount = COUNT_BIG(*)
    FROM [raw].[retail_transactions];

    IF @RawLineCount <> @ExpectedRawLines
    BEGIN
        ;THROW 51004, N'Raw record count does not match the approved 1,067,371-row baseline.', 1;
    END;

    SELECT @WorksheetCount = COUNT_BIG(*)
    FROM
    (
        SELECT CONVERT(VARBINARY(256), [source_sheet]) AS [source_sheet_key]
        FROM [raw].[retail_transactions]
        GROUP BY CONVERT(VARBINARY(256), [source_sheet])
    ) AS source_sheets;

    IF @WorksheetCount <> 2
    BEGIN
        ;THROW 51005, N'Scenario B pairing expects exactly two distinct source worksheets.', 1;
    END;

    -- ========================================================================
    -- Step A: Seed mapping keys, but never replace an existing mapping decision.
    -- DISTINCT includes the binary key so case/trailing-space variants survive.
    -- Descriptions and standardised geography remain NULL for Task 3.4 review.
    -- ========================================================================
    INSERT INTO [clean].[product_mapping]
    (
        [stock_code_key],
        [stock_code],
        [canonical_description],
        [has_description_conflict],
        [product_category],
        [is_merchandise],
        [mapping_status],
        [mapping_version]
    )
    SELECT
        source_codes.[stock_code_key],
        source_codes.[stock_code],
        NULL,
        NULL,
        NULL,
        NULL,
        N'unreviewed',
        @ProductMappingVersion
    FROM
    (
        SELECT DISTINCT
            CONVERT(VARBINARY(40), r.[stock_code]) AS [stock_code_key],
            r.[stock_code]
        FROM [raw].[retail_transactions] AS r
    ) AS source_codes
    WHERE NOT EXISTS
    (
        SELECT 1
        FROM [clean].[product_mapping] AS p
        WHERE p.[stock_code_key] = source_codes.[stock_code_key]
    );

    INSERT INTO [clean].[country_mapping]
    (
        [source_country_key],
        [source_country],
        [standard_country],
        [standard_region],
        [mapping_status],
        [mapping_version]
    )
    SELECT
        source_countries.[source_country_key],
        source_countries.[source_country],
        NULL,
        NULL,
        N'unreviewed',
        @CountryMappingVersion
    FROM
    (
        SELECT DISTINCT
            CONVERT(VARBINARY(100), r.[country]) AS [source_country_key],
            r.[country] AS [source_country]
        FROM [raw].[retail_transactions] AS r
    ) AS source_countries
    WHERE NOT EXISTS
    (
        SELECT 1
        FROM [clean].[country_mapping] AS c
        WHERE c.[source_country_key] = source_countries.[source_country_key]
    );

    DECLARE @ProductMappingCount BIGINT;
    DECLARE @CountryMappingCount BIGINT;

    SELECT @ProductMappingCount = COUNT_BIG(*)
    FROM [clean].[product_mapping];

    SELECT @CountryMappingCount = COUNT_BIG(*)
    FROM [clean].[country_mapping];

    IF @ProductMappingCount <> @ExpectedProductCodes
       OR @CountryMappingCount <> @ExpectedCountries
    BEGIN
        ;THROW 51006, N'Product or country mapping counts do not match the raw distinct-key baseline.', 1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM [clean].[product_mapping]
        WHERE CONVERT(VARBINARY(20), [mapping_version])
            <> CONVERT(VARBINARY(20), @ProductMappingVersion)
    )
       OR EXISTS
    (
        SELECT 1
        FROM [clean].[country_mapping]
        WHERE CONVERT(VARBINARY(20), [mapping_version])
            <> CONVERT(VARBINARY(20), @CountryMappingVersion)
    )
    BEGIN
        ;THROW 51007, N'Existing mapping versions differ from this clean-layer run; review them before loading.', 1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM [clean].[product_mapping]
        WHERE [mapping_status] <> N'unreviewed'
           OR [canonical_description] IS NOT NULL
           OR [has_description_conflict] IS NOT NULL
           OR [product_category] IS NOT NULL
           OR [is_merchandise] IS NOT NULL
           OR [reviewed_at] IS NOT NULL
    )
       OR EXISTS
    (
        SELECT 1
        FROM [clean].[country_mapping]
        WHERE [mapping_status] <> N'unreviewed'
           OR [standard_country] IS NOT NULL
           OR [standard_region] IS NOT NULL
           OR [reviewed_at] IS NOT NULL
    )
    BEGIN
        ;THROW 51013, N'Mapping classifications already exist. Review the mapping state before running Task 3.2.', 1;
    END;

    -- ========================================================================
    -- Steps B-C: Count each exact business group and worksheet, then rank.
    -- Binary text keys preserve exact text; PARTITION BY keeps NULL descriptions
    -- and customer IDs together without converting NULL into a sentinel value.
    -- The worksheet key is also binary, so ties use the exact worksheet name.
    -- ========================================================================
    IF OBJECT_ID(N'tempdb..#DedupDecisions') IS NOT NULL
    BEGIN
        DROP TABLE [#DedupDecisions];
    END;

    ;WITH source_rows AS
    (
        SELECT
            r.[raw_transaction_id],
            r.[invoice],
            CONVERT(VARBINARY(40), r.[invoice]) AS [invoice_key],
            r.[stock_code],
            CONVERT(VARBINARY(40), r.[stock_code]) AS [stock_code_key],
            r.[description],
            CONVERT(VARBINARY(200), r.[description]) AS [description_key],
            r.[quantity],
            r.[invoice_date],
            r.[unit_price],
            r.[customer_id],
            r.[country],
            CONVERT(VARBINARY(100), r.[country]) AS [country_key],
            r.[source_sheet],
            CONVERT(VARBINARY(256), r.[source_sheet]) AS [source_sheet_key],
            CAST(r.[quantity] AS DECIMAL(19,0))
                * CAST(r.[unit_price] AS DECIMAL(12,4)) AS [signed_line_amount]
        FROM [raw].[retail_transactions] AS r
    ),
    worksheet_counts AS
    (
        SELECT
            s.*,
            COUNT_BIG(*) OVER
            (
                PARTITION BY
                    s.[invoice_key],
                    s.[stock_code_key],
                    s.[description_key],
                    s.[quantity],
                    s.[invoice_date],
                    s.[unit_price],
                    s.[customer_id],
                    s.[country_key],
                    s.[source_sheet_key]
            ) AS [occurrences_in_sheet],
            COUNT_BIG(*) OVER
            (
                PARTITION BY
                    s.[invoice_key],
                    s.[stock_code_key],
                    s.[description_key],
                    s.[quantity],
                    s.[invoice_date],
                    s.[unit_price],
                    s.[customer_id],
                    s.[country_key]
            ) AS [exact_group_occurrences],
            MIN(s.[raw_transaction_id]) OVER
            (
                PARTITION BY
                    s.[invoice_key],
                    s.[stock_code_key],
                    s.[description_key],
                    s.[quantity],
                    s.[invoice_date],
                    s.[unit_price],
                    s.[customer_id],
                    s.[country_key]
            ) AS [exact_group_id]
        FROM source_rows AS s
    ),
    group_maxima AS
    (
        SELECT
            w.*,
            MAX(w.[occurrences_in_sheet]) OVER
            (
                PARTITION BY
                    w.[invoice_key],
                    w.[stock_code_key],
                    w.[description_key],
                    w.[quantity],
                    w.[invoice_date],
                    w.[unit_price],
                    w.[customer_id],
                    w.[country_key]
            ) AS [maximum_sheet_occurrences]
        FROM worksheet_counts AS w
    ),
    ranked_rows AS
    (
        SELECT
            g.*,
            ROW_NUMBER() OVER
            (
                PARTITION BY
                    g.[invoice_key],
                    g.[stock_code_key],
                    g.[description_key],
                    g.[quantity],
                    g.[invoice_date],
                    g.[unit_price],
                    g.[customer_id],
                    g.[country_key]
                ORDER BY
                    g.[occurrences_in_sheet] DESC,
                    g.[source_sheet_key],
                    g.[raw_transaction_id]
            ) AS [worksheet_occurrence_sequence]
        FROM group_maxima AS g
    ),
    classified_rows AS
    (
        SELECT
            r.*,
            CASE
                WHEN r.[worksheet_occurrence_sequence]
                     <= r.[maximum_sheet_occurrences]
                    THEN 'retained'
                ELSE 'excluded'
            END AS [disposition],
            CASE
                WHEN r.[worksheet_occurrence_sequence]
                     > r.[maximum_sheet_occurrences]
                    THEN 'excluded_cross_sheet_duplicate'
                WHEN r.[exact_group_occurrences] = 1
                    THEN 'retained_unique'
                WHEN r.[exact_group_occurrences]
                     = r.[maximum_sheet_occurrences]
                    THEN 'retained_within_sheet_multiplicity'
                ELSE 'retained_cross_sheet_preferred'
            END AS [reason_code]
        FROM ranked_rows AS r
    ),
    paired_sequences AS
    (
        SELECT
            c.*,
            ROW_NUMBER() OVER
            (
                PARTITION BY c.[exact_group_id], c.[disposition]
                ORDER BY c.[source_sheet_key], c.[raw_transaction_id]
            ) AS [disposition_sequence]
        FROM classified_rows AS c
    )
    SELECT
        p.[raw_transaction_id],
        p.[invoice],
        p.[invoice_key],
        p.[stock_code],
        p.[stock_code_key],
        p.[description],
        p.[description_key],
        p.[quantity],
        p.[invoice_date],
        p.[unit_price],
        p.[customer_id],
        p.[country],
        p.[country_key],
        p.[source_sheet],
        p.[source_sheet_key],
        p.[signed_line_amount],
        p.[exact_group_id],
        p.[exact_group_occurrences],
        p.[occurrences_in_sheet],
        p.[maximum_sheet_occurrences],
        p.[worksheet_occurrence_sequence],
        p.[disposition],
        p.[reason_code],
        p.[disposition_sequence],
        CONVERT(BIGINT, NULL) AS [deduplicated_to_raw_transaction_id]
    INTO [#DedupDecisions]
    FROM paired_sequences AS p;

    CREATE UNIQUE CLUSTERED INDEX [CX_DedupDecisions_RawTransactionId]
        ON [#DedupDecisions] ([raw_transaction_id]);

    CREATE NONCLUSTERED INDEX [IX_DedupDecisions_GroupDisposition]
        ON [#DedupDecisions]
        (
            [exact_group_id],
            [disposition],
            [disposition_sequence]
        )
        INCLUDE ([raw_transaction_id]);

    -- ========================================================================
    -- Step D: Pair each excluded row to the same-sequence retained row.
    -- Because this source contains exactly two worksheets, excluded multiplicity
    -- cannot exceed the preferred worksheet's retained multiplicity.
    -- ========================================================================
    UPDATE excluded_row
    SET [deduplicated_to_raw_transaction_id] = retained_row.[raw_transaction_id]
    FROM [#DedupDecisions] AS excluded_row
    INNER JOIN [#DedupDecisions] AS retained_row
        ON retained_row.[exact_group_id] = excluded_row.[exact_group_id]
       AND retained_row.[disposition] = 'retained'
       AND retained_row.[disposition_sequence]
            = excluded_row.[disposition_sequence]
    WHERE excluded_row.[disposition] = 'excluded';

    DECLARE @DecisionCount BIGINT;
    DECLARE @DecisionRetainedCount BIGINT;
    DECLARE @DecisionExcludedCount BIGINT;
    DECLARE @DecisionRetainedAmount DECIMAL(38,4);
    DECLARE @DecisionExcludedAmount DECIMAL(38,4);
    DECLARE @DecisionRetainedQuantity BIGINT;
    DECLARE @DecisionExcludedQuantity BIGINT;
    DECLARE @UnpairedExcludedCount BIGINT;
    DECLARE @InsertedCleanCount BIGINT;
    DECLARE @InsertedAuditCount BIGINT;

    SELECT
        @DecisionCount = COUNT_BIG(*),
        @DecisionRetainedCount = SUM
        (
            CASE WHEN [disposition] = 'retained'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @DecisionExcludedCount = SUM
        (
            CASE WHEN [disposition] = 'excluded'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @DecisionRetainedAmount = SUM
        (
            CASE WHEN [disposition] = 'retained'
                 THEN [signed_line_amount]
                 ELSE CONVERT(DECIMAL(32,4), 0) END
        ),
        @DecisionExcludedAmount = SUM
        (
            CASE WHEN [disposition] = 'excluded'
                 THEN [signed_line_amount]
                 ELSE CONVERT(DECIMAL(32,4), 0) END
        ),
        @DecisionRetainedQuantity = SUM
        (
            CASE WHEN [disposition] = 'retained'
                 THEN CONVERT(BIGINT, [quantity])
                 ELSE CONVERT(BIGINT, 0) END
        ),
        @DecisionExcludedQuantity = SUM
        (
            CASE WHEN [disposition] = 'excluded'
                 THEN CONVERT(BIGINT, [quantity])
                 ELSE CONVERT(BIGINT, 0) END
        )
    FROM [#DedupDecisions];

    SELECT @UnpairedExcludedCount = COUNT_BIG(*)
    FROM [#DedupDecisions]
    WHERE [disposition] = 'excluded'
      AND [deduplicated_to_raw_transaction_id] IS NULL;

    IF @DecisionCount <> @ExpectedRawLines
       OR @DecisionRetainedCount <> @ExpectedRetainedLines
       OR @DecisionExcludedCount <> @ExpectedExcludedLines
       OR @DecisionRetainedQuantity <> @ExpectedRetainedQuantity
       OR @DecisionExcludedQuantity <> @ExpectedExcludedQuantity
       OR @DecisionRetainedAmount <> @ExpectedRetainedAmount
       OR @DecisionExcludedAmount <> @ExpectedExcludedAmount
       OR @UnpairedExcludedCount <> 0
    BEGIN
        ;THROW 51008, N'Scenario B decision-stage counts, signed totals, or duplicate pairings do not match approved controls.', 1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM [#DedupDecisions] AS excluded_row
        LEFT JOIN [#DedupDecisions] AS retained_row
            ON retained_row.[raw_transaction_id]
                = excluded_row.[deduplicated_to_raw_transaction_id]
        WHERE excluded_row.[disposition] = 'excluded'
          AND
          (
              retained_row.[raw_transaction_id] IS NULL
              OR retained_row.[disposition] <> 'retained'
              OR retained_row.[exact_group_id] <> excluded_row.[exact_group_id]
              OR retained_row.[disposition_sequence]
                    <> excluded_row.[disposition_sequence]
          )
    )
    BEGIN
        ;THROW 51009, N'An excluded row is not paired with its corresponding retained exact-match occurrence.', 1;
    END;

    -- ========================================================================
    -- Step E: Insert retained records only. Classification mirrors Task 2.6.
    -- Eligibility stays 0 and IQR flags stay NULL until their later review tasks.
    -- signed_line_amount and processed_at are supplied by the table definition.
    -- ========================================================================
    INSERT INTO [clean].[retail_transactions]
    (
        [raw_transaction_id],
        [invoice],
        [invoice_key],
        [stock_code],
        [stock_code_key],
        [quantity],
        [unit_price],
        [invoice_date],
        [customer_id],
        [source_country],
        [source_country_key],
        [transaction_category],
        [quantity_outlier_flag],
        [price_outlier_flag],
        [is_sales_eligible],
        [is_cancellation_eligible],
        [is_customer_kpi_eligible],
        [product_mapping_version],
        [country_mapping_version],
        [cleaning_rule_version]
    )
    SELECT
        d.[raw_transaction_id],
        d.[invoice],
        d.[invoice_key],
        d.[stock_code],
        d.[stock_code_key],
        d.[quantity],
        d.[unit_price],
        d.[invoice_date],
        d.[customer_id],
        d.[country],
        d.[country_key],
        CASE
            WHEN d.[unit_price] < 0
                THEN 'negative_price'
            WHEN d.[quantity] > 0 AND d.[unit_price] = 0
                THEN 'zero_price_positive_quantity'
            WHEN d.[quantity] < 0 AND d.[unit_price] = 0
                THEN 'zero_price_negative_quantity'
            WHEN UNICODE(LEFT(d.[invoice], 1)) = 67
             AND d.[quantity] > 0
             AND d.[unit_price] > 0
                THEN 'positive_quantity_cancellation'
            WHEN COALESCE(UNICODE(LEFT(d.[invoice], 1)), -1) <> 67
             AND d.[quantity] < 0
             AND d.[unit_price] > 0
                THEN 'negative_quantity_non_cancellation'
            WHEN COALESCE(UNICODE(LEFT(d.[invoice], 1)), -1) <> 67
             AND d.[quantity] > 0
             AND d.[unit_price] > 0
                THEN 'potential_sale'
            WHEN UNICODE(LEFT(d.[invoice], 1)) = 67
             AND d.[quantity] < 0
             AND d.[unit_price] > 0
                THEN 'potential_cancellation'
            ELSE 'other'
        END,
        NULL,
        NULL,
        0,
        0,
        0,
        @ProductMappingVersion,
        @CountryMappingVersion,
        @CleaningRuleVersion
    FROM [#DedupDecisions] AS d
    WHERE d.[disposition] = 'retained';

    SET @InsertedCleanCount = @@ROWCOUNT;

    IF @InsertedCleanCount <> @ExpectedRetainedLines
    BEGIN
        ;THROW 51010, N'Inserted clean-row count does not match the Scenario B target.', 1;
    END;

    -- ========================================================================
    -- Step F: Write one disposition for every raw ID after retained inserts.
    -- The audit FK points excluded rows to retained clean transactions.
    -- ========================================================================
    INSERT INTO [clean].[transaction_audit]
    (
        [raw_transaction_id],
        [disposition],
        [reason_code],
        [deduplicated_to_raw_transaction_id],
        [cleaning_rule_version]
    )
    SELECT
        d.[raw_transaction_id],
        d.[disposition],
        d.[reason_code],
        d.[deduplicated_to_raw_transaction_id],
        @CleaningRuleVersion
    FROM [#DedupDecisions] AS d;

    SET @InsertedAuditCount = @@ROWCOUNT;

    IF @InsertedAuditCount <> @ExpectedRawLines
    BEGIN
        ;THROW 51011, N'Inserted audit-row count does not match the raw baseline.', 1;
    END;

    -- ========================================================================
    -- Step G: Reconcile the committed candidate against every acceptance control.
    -- Any mismatch throws before COMMIT, so clean rows, audit, and mappings roll
    -- back together. No source raw values are updated or deleted.
    -- ========================================================================
    DECLARE @CleanLineCount BIGINT;
    DECLARE @AuditLineCount BIGINT;
    DECLARE @ExcludedLineCount BIGINT;
    DECLARE @MissingAuditCount BIGINT;
    DECLARE @UnexpectedCleanCount BIGINT;
    DECLARE @MissingRetainedCount BIGINT;
    DECLARE @InvalidDuplicateReferenceCount BIGINT;
    DECLARE @RetainedAttributeMismatchCount BIGINT;
    DECLARE @RetainedInvoiceCount BIGINT;
    DECLARE @RetainedKnownCustomerCount BIGINT;
    DECLARE @RetainedSignedQuantity BIGINT;
    DECLARE @ExcludedSignedQuantity BIGINT;
    DECLARE @RetainedSignedAmount DECIMAL(38,4);
    DECLARE @ExcludedSignedAmount DECIMAL(38,4);
    DECLARE @RawSignedQuantity BIGINT;
    DECLARE @RawSignedAmount DECIMAL(38,4);
    DECLARE @RecordReconciliationDifference BIGINT;
    DECLARE @FinancialReconciliationDifference DECIMAL(38,4);
    DECLARE @MappingVersionMismatchCount BIGINT;

    SELECT @CleanLineCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions];

    SELECT
        @AuditLineCount = COUNT_BIG(*),
        @ExcludedLineCount = SUM
        (
            CASE WHEN [disposition] = 'excluded'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        )
    FROM [clean].[transaction_audit];

    SELECT @MissingAuditCount = COUNT_BIG(*)
    FROM [raw].[retail_transactions] AS r
    LEFT JOIN [clean].[transaction_audit] AS a
        ON a.[raw_transaction_id] = r.[raw_transaction_id]
    WHERE a.[raw_transaction_id] IS NULL;

    SELECT @UnexpectedCleanCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions] AS c
    LEFT JOIN [#DedupDecisions] AS d
        ON d.[raw_transaction_id] = c.[raw_transaction_id]
    WHERE d.[raw_transaction_id] IS NULL
       OR d.[disposition] <> 'retained';

    SELECT @MissingRetainedCount = COUNT_BIG(*)
    FROM [#DedupDecisions] AS d
    LEFT JOIN [clean].[retail_transactions] AS c
        ON c.[raw_transaction_id] = d.[raw_transaction_id]
    WHERE d.[disposition] = 'retained'
      AND c.[raw_transaction_id] IS NULL;

    SELECT @InvalidDuplicateReferenceCount = COUNT_BIG(*)
    FROM [clean].[transaction_audit] AS a
    INNER JOIN [#DedupDecisions] AS d
        ON d.[raw_transaction_id] = a.[raw_transaction_id]
    LEFT JOIN [#DedupDecisions] AS target_row
        ON target_row.[raw_transaction_id]
            = a.[deduplicated_to_raw_transaction_id]
    LEFT JOIN [clean].[retail_transactions] AS target_clean
        ON target_clean.[raw_transaction_id] = target_row.[raw_transaction_id]
    WHERE d.[disposition] = 'excluded'
      AND
      (
          a.[disposition] <> 'excluded'
          OR a.[disposition] <> d.[disposition]
          OR a.[reason_code] <> 'excluded_cross_sheet_duplicate'
          OR a.[reason_code] <> d.[reason_code]
          OR
          (
              a.[deduplicated_to_raw_transaction_id]
                  <> d.[deduplicated_to_raw_transaction_id]
              OR
              (
                  a.[deduplicated_to_raw_transaction_id] IS NULL
                  AND d.[deduplicated_to_raw_transaction_id] IS NOT NULL
              )
              OR
              (
                  a.[deduplicated_to_raw_transaction_id] IS NOT NULL
                  AND d.[deduplicated_to_raw_transaction_id] IS NULL
              )
          )
          OR a.[deduplicated_to_raw_transaction_id] IS NULL
          OR target_row.[raw_transaction_id] IS NULL
          OR target_row.[disposition] <> 'retained'
          OR target_row.[exact_group_id] <> d.[exact_group_id]
          OR target_row.[disposition_sequence] <> d.[disposition_sequence]
          OR target_clean.[raw_transaction_id] IS NULL
      );

    SELECT @RetainedAttributeMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions] AS c
    INNER JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = c.[raw_transaction_id]
    INNER JOIN [#DedupDecisions] AS d
        ON d.[raw_transaction_id] = c.[raw_transaction_id]
    WHERE d.[disposition] = 'retained'
      AND
      (
          c.[invoice_key] <> CONVERT(VARBINARY(40), r.[invoice])
          OR c.[stock_code_key] <> CONVERT(VARBINARY(40), r.[stock_code])
          OR c.[quantity] <> r.[quantity]
          OR c.[unit_price] <> r.[unit_price]
          OR c.[invoice_date] <> r.[invoice_date]
          OR
          (
              c.[customer_id] <> r.[customer_id]
              OR (c.[customer_id] IS NULL AND r.[customer_id] IS NOT NULL)
              OR (c.[customer_id] IS NOT NULL AND r.[customer_id] IS NULL)
          )
          OR c.[source_country_key] <> CONVERT(VARBINARY(100), r.[country])
          OR d.[description_key] <> CONVERT(VARBINARY(200), r.[description])
          OR (d.[description_key] IS NULL AND r.[description] IS NOT NULL)
          OR (d.[description_key] IS NOT NULL AND r.[description] IS NULL)
      );

    SELECT
        @RetainedInvoiceCount = COUNT(DISTINCT [invoice_key]),
        @RetainedKnownCustomerCount = COUNT(DISTINCT [customer_id]),
        @RetainedSignedQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @RetainedSignedAmount = SUM([signed_line_amount])
    FROM [clean].[retail_transactions];

    SELECT
        @ExcludedSignedQuantity = SUM(CONVERT(BIGINT, d.[quantity])),
        @ExcludedSignedAmount = SUM(d.[signed_line_amount])
    FROM [#DedupDecisions] AS d
    WHERE d.[disposition] = 'excluded';

    SELECT
        @RawSignedQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @RawSignedAmount = SUM
        (
            CAST([quantity] AS DECIMAL(19,0))
            * CAST([unit_price] AS DECIMAL(12,4))
        )
    FROM [raw].[retail_transactions];

    SET @RecordReconciliationDifference =
        @RawLineCount - @CleanLineCount - @ExcludedLineCount;
    -- Narrow before subtraction so SQL Server cannot reduce scale when
    -- subtracting two DECIMAL(38,4) aggregates.
    SET @FinancialReconciliationDifference =
        CONVERT(DECIMAL(28,4), @RawSignedAmount)
        - CONVERT(DECIMAL(28,4), @RetainedSignedAmount)
        - CONVERT(DECIMAL(28,4), @ExcludedSignedAmount);

    SELECT @MappingVersionMismatchCount = COUNT_BIG(*)
    FROM [clean].[vw_retail_transactions]
    WHERE [mapping_versions_match] = 0;

    IF @CleanLineCount <> @ExpectedRetainedLines
       OR @ExcludedLineCount <> @ExpectedExcludedLines
       OR @AuditLineCount <> @ExpectedRawLines
       OR @MissingAuditCount <> 0
       OR @UnexpectedCleanCount <> 0
       OR @MissingRetainedCount <> 0
       OR @InvalidDuplicateReferenceCount <> 0
       OR @RetainedAttributeMismatchCount <> 0
       OR @RetainedInvoiceCount <> @ExpectedDistinctInvoices
       OR @RetainedKnownCustomerCount <> @ExpectedKnownCustomers
       OR @RetainedSignedQuantity <> @ExpectedRetainedQuantity
       OR @ExcludedSignedQuantity <> @ExpectedExcludedQuantity
       OR @RetainedSignedAmount <> @ExpectedRetainedAmount
       OR @ExcludedSignedAmount <> @ExpectedExcludedAmount
       OR @RecordReconciliationDifference <> 0
       OR @FinancialReconciliationDifference <> 0
       OR @RawSignedQuantity <> 10608492
       OR @RawSignedAmount <> CONVERT(DECIMAL(38,4), 19287250.5680)
       OR @MappingVersionMismatchCount <> 0
    BEGIN
        ;THROW 51012, N'Final reconciliation failed. The complete load has been rolled back.', 1;
    END;

    -- Verify all persisted audit decisions, including retained rows.
    -- EXCEPT compares NULL values consistently; PK and count checks above
    -- establish that no additional audit records can exist.
    IF EXISTS
    (
        SELECT
            [raw_transaction_id],
            [disposition],
            [reason_code],
            [deduplicated_to_raw_transaction_id]
        FROM [#DedupDecisions]

        EXCEPT

        SELECT
            [raw_transaction_id],
            [disposition],
            [reason_code],
            [deduplicated_to_raw_transaction_id]
        FROM [clean].[transaction_audit]
    )
    BEGIN
        ;THROW 51014,
            N'Persisted audit decisions differ from calculated decisions.', 1;
    END;

    COMMIT TRANSACTION;

    -- Results appear only after a successful commit.
    SELECT
        @RawLineCount AS [raw_transaction_lines],
        @CleanLineCount AS [clean_transaction_lines],
        @ExcludedLineCount AS [excluded_transaction_lines],
        @AuditLineCount AS [audit_records],
        @ProductMappingCount AS [product_mapping_records],
        @CountryMappingCount AS [country_mapping_records],
        @RetainedInvoiceCount AS [retained_distinct_invoices],
        @RetainedKnownCustomerCount AS [retained_known_customers],
        @RetainedSignedQuantity AS [retained_signed_quantity],
        @ExcludedSignedQuantity AS [excluded_signed_quantity],
        @RetainedSignedAmount AS [retained_signed_amount],
        @ExcludedSignedAmount AS [excluded_signed_amount],
        @RecordReconciliationDifference AS [record_reconciliation_difference],
        @FinancialReconciliationDifference AS [financial_reconciliation_difference],
        @MissingAuditCount AS [missing_audit_records],
        @InvalidDuplicateReferenceCount AS [invalid_duplicate_references],
        @RetainedAttributeMismatchCount AS [retained_attribute_mismatches],
        @MappingVersionMismatchCount AS [mapping_version_mismatches];
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0
    BEGIN
        ROLLBACK TRANSACTION;
    END;

    THROW;
END CATCH;
GO
