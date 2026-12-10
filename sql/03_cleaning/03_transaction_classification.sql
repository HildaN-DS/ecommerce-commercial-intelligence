-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Purpose: Validate transaction classes and flag global-IQR sales outliers
-- Database: EcommerceAnalytics (SQL Server 2019+)
--
-- The transaction_category column is validated, never reassigned. IQR bounds
-- are recalculated over retained potential_sale records only. Re-running this
-- script produces the same flags and does not change eligibility decisions.
-- ============================================================================

USE [EcommerceAnalytics];
GO

-- Require a standalone transaction; do not roll back a caller's transaction.
-- Keep the guard and the operation in the same batch so RETURN stops the run.
IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR(
        N'An existing transaction is active. Use a fresh session.',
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

-- Clear temporary results from a previous run in this SQL session.
DROP TABLE IF EXISTS #IqrThresholds;
DROP TABLE IF EXISTS #IqrThresholdComparison;
DROP TABLE IF EXISTS #ClassificationSummary;
DROP TABLE IF EXISTS #OutlierDistribution;

BEGIN TRY
    BEGIN TRANSACTION;

    -- Prevent concurrent scripts from calculating and applying different flags.
    DECLARE @ApplicationLockResult INT;
    EXEC @ApplicationLockResult = sys.sp_getapplock
        @Resource = N'clean.transaction_classification_iqr',
        @LockMode = N'Exclusive',
        @LockOwner = N'Transaction',
        @LockTimeout = 0;

    IF @ApplicationLockResult < 0
    BEGIN
        ;THROW 51100, N'Another transaction-classification/IQR run is active.', 1;
    END;

    IF DB_NAME() <> N'EcommerceAnalytics'
    BEGIN
        ;THROW 51101, N'Run this script in EcommerceAnalytics.', 1;
    END;

    IF OBJECT_ID(N'raw.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.transaction_audit', N'U') IS NULL
       OR OBJECT_ID(N'clean.vw_retail_transactions', N'V') IS NULL
    BEGIN
        ;THROW 51102, N'Required raw or clean-layer objects are missing.', 1;
    END;

    DECLARE @ExpectedRawRecords BIGINT = 1067371;
    DECLARE @ExpectedCleanRecords BIGINT = 1044848;
    DECLARE @ExpectedAuditRecords BIGINT = 1067371;
    DECLARE @ExpectedExcludedRecords BIGINT = 22523;
    DECLARE @ExpectedRawQuantity BIGINT = 10608492;
    DECLARE @ExpectedCleanQuantity BIGINT = 10441844;
    DECLARE @ExpectedExcludedQuantity BIGINT = 166648;
    DECLARE @ExpectedCleanAmount DECIMAL(38,4) = 18909762.1180;
    DECLARE @ExpectedExcludedAmount DECIMAL(38,4) = 377488.4500;
    DECLARE @ExpectedRawAmount DECIMAL(38,4) = 19287250.5680;
    DECLARE @PreviousRuleVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @CurrentRuleVersion VARCHAR(20) = 'P3.3-Class-IQR-v1';

    DECLARE @RawRecordCount BIGINT;
    DECLARE @CleanRecordCount BIGINT;
    DECLARE @AuditRecordCount BIGINT;
    DECLARE @ExcludedRecordCount BIGINT;
    DECLARE @MissingAuditCount BIGINT;
    DECLARE @AuditCleanMismatchCount BIGINT;
    DECLARE @ClassificationMismatchCount BIGINT;
    DECLARE @PositiveEligibilityCount BIGINT;
    DECLARE @RuleVersionMismatchCount BIGINT;
    DECLARE @AuditRuleVersionMismatchCount BIGINT;
    DECLARE @MappingVersionMismatchCount BIGINT;
    DECLARE @PotentialSaleCount BIGINT;
    DECLARE @PotentialSaleAmount DECIMAL(38,4);
    DECLARE @UnclassifiedPotentialSales BIGINT;
    DECLARE @FlagsOutsidePopulation BIGINT;
    DECLARE @OutlierFlagMismatchCount BIGINT;
    DECLARE @PostUpdateCleanRecordCount BIGINT;
    DECLARE @PostUpdateCleanSignedQuantity BIGINT;
    DECLARE @PostUpdateCleanSignedAmount DECIMAL(38,4);
    DECLARE @RawSignedQuantity BIGINT;
    DECLARE @CleanSignedQuantity BIGINT;
    DECLARE @ExcludedSignedQuantity BIGINT;
    DECLARE @RawSignedAmount DECIMAL(38,4);
    DECLARE @CleanSignedAmount DECIMAL(38,4);
    DECLARE @ExcludedSignedAmount DECIMAL(38,4);
    DECLARE @RecordReconciliationDifference BIGINT;
    DECLARE @QuantityReconciliationDifference BIGINT;
    DECLARE @FinancialReconciliationDifference DECIMAL(38,4);
    DECLARE @CurrentOutlierRecords BIGINT;
    DECLARE @CurrentOutlierAmount DECIMAL(38,4);
    DECLARE @CurrentOutlierRecordPct DECIMAL(10,2);
    DECLARE @CurrentOutlierAmountPct DECIMAL(10,2);
    DECLARE @UpdatedRecordCount BIGINT;
    DECLARE @ClassificationSummaryRecordCount BIGINT;
    DECLARE @ClassificationSummaryQuantity BIGINT;
    DECLARE @ClassificationSummaryAmount DECIMAL(38,4);
    DECLARE @OutlierDistributionRecordCount BIGINT;
    DECLARE @OutlierDistributionAmount DECIMAL(38,4);

    -- ========================================================================
    -- Preconditions: Task 3.2 must have completed, and later rule versions
    -- must not be overwritten by a rerun of this task.
    -- ========================================================================
    SELECT @RawRecordCount = COUNT_BIG(*)
    FROM [raw].[retail_transactions];

    SELECT
        @CleanRecordCount = COUNT_BIG(*),
        @CleanSignedQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @CleanSignedAmount = SUM([signed_line_amount])
    FROM [clean].[retail_transactions];

    SELECT
        @AuditRecordCount = COUNT_BIG(*),
        @ExcludedRecordCount = SUM
        (
            CASE WHEN [disposition] = 'excluded'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @AuditRuleVersionMismatchCount = SUM
        (
            CASE
                WHEN CONVERT(VARBINARY(20), [cleaning_rule_version])
                   <> CONVERT(VARBINARY(20), @PreviousRuleVersion)
                THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0)
            END
        )
    FROM [clean].[transaction_audit];

    SELECT @MissingAuditCount = COUNT_BIG(*)
    FROM [raw].[retail_transactions] AS r
    LEFT JOIN [clean].[transaction_audit] AS a
        ON a.[raw_transaction_id] = r.[raw_transaction_id]
    WHERE a.[raw_transaction_id] IS NULL;

    SELECT @AuditCleanMismatchCount = COUNT_BIG(*)
    FROM [clean].[transaction_audit] AS a
    LEFT JOIN [clean].[retail_transactions] AS c
        ON c.[raw_transaction_id] = a.[raw_transaction_id]
    WHERE (a.[disposition] = 'retained' AND c.[raw_transaction_id] IS NULL)
       OR (a.[disposition] = 'excluded' AND c.[raw_transaction_id] IS NOT NULL);

    IF @RawRecordCount <> @ExpectedRawRecords
       OR @CleanRecordCount <> @ExpectedCleanRecords
       OR @AuditRecordCount <> @ExpectedAuditRecords
       OR @ExcludedRecordCount <> @ExpectedExcludedRecords
       OR @MissingAuditCount <> 0
       OR @AuditCleanMismatchCount <> 0
    BEGIN
        ;THROW 51103, N'Raw, clean, and audit row counts do not match the completed Scenario B load.', 1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM [clean].[retail_transactions]
        WHERE CONVERT(VARBINARY(20), [cleaning_rule_version])
              NOT IN
              (
                  CONVERT(VARBINARY(20), @PreviousRuleVersion),
                  CONVERT(VARBINARY(20), @CurrentRuleVersion)
              )
    )
    BEGIN
        ;THROW 51104, N'A later clean-rule version is present. Refusing to downgrade it.', 1;
    END;

    SELECT @MappingVersionMismatchCount = COUNT_BIG(*)
    FROM [clean].[vw_retail_transactions]
    WHERE [mapping_versions_match] = 0;

    SELECT @PositiveEligibilityCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE [is_sales_eligible] = 1
       OR [is_cancellation_eligible] = 1
       OR [is_customer_kpi_eligible] = 1;

    IF @AuditRuleVersionMismatchCount <> 0
       OR @MappingVersionMismatchCount <> 0
       OR @PositiveEligibilityCount <> 0
    BEGIN
        ;THROW 51105, N'Rule/mapping versions or analytical eligibility do not match the expected Task 3.2 state.', 1;
    END;

    -- Validate the stored labels against the Task 2.6 business rules.
    -- UNICODE = 67 tests an uppercase C only; lowercase c is not a cancellation.
    SELECT @ClassificationMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions] AS c
    CROSS APPLY
    (
        VALUES
        (
            CASE
                WHEN c.[unit_price] < 0
                    THEN 'negative_price'
                WHEN c.[quantity] > 0 AND c.[unit_price] = 0
                    THEN 'zero_price_positive_quantity'
                WHEN c.[quantity] < 0 AND c.[unit_price] = 0
                    THEN 'zero_price_negative_quantity'
                WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
                 AND c.[quantity] > 0
                 AND c.[unit_price] > 0
                    THEN 'positive_quantity_cancellation'
                WHEN COALESCE(UNICODE(LEFT(c.[invoice], 1)), -1) <> 67
                 AND c.[quantity] < 0
                 AND c.[unit_price] > 0
                    THEN 'negative_quantity_non_cancellation'
                WHEN COALESCE(UNICODE(LEFT(c.[invoice], 1)), -1) <> 67
                 AND c.[quantity] > 0
                 AND c.[unit_price] > 0
                    THEN 'potential_sale'
                WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
                 AND c.[quantity] < 0
                 AND c.[unit_price] > 0
                    THEN 'potential_cancellation'
                ELSE 'other'
            END
        )
    ) AS [expected]([transaction_category])
    WHERE CONVERT(VARBINARY(40), c.[transaction_category])
        <> CONVERT(VARBINARY(40), [expected].[transaction_category]);

    IF @ClassificationMismatchCount <> 0
    BEGIN
        ;THROW 51106, N'Stored transaction categories do not match their source attributes. No reclassification was performed.', 1;
    END;

    -- Reconcile the raw total to retained clean rows plus Scenario B exclusions.
    SELECT
        @RawSignedQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @RawSignedAmount = SUM
        (
            CAST([quantity] AS DECIMAL(19,0))
            * CAST([unit_price] AS DECIMAL(12,4))
        )
    FROM [raw].[retail_transactions];

    SELECT
        @ExcludedSignedQuantity = SUM(CONVERT(BIGINT, r.[quantity])),
        @ExcludedSignedAmount = SUM
        (
            CAST(r.[quantity] AS DECIMAL(19,0))
            * CAST(r.[unit_price] AS DECIMAL(12,4))
        )
    FROM [clean].[transaction_audit] AS a
    INNER JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = a.[raw_transaction_id]
    WHERE a.[disposition] = 'excluded';

    SET @RecordReconciliationDifference =
        @RawRecordCount - @CleanRecordCount - @ExcludedRecordCount;
    SET @QuantityReconciliationDifference =
        @RawSignedQuantity - @CleanSignedQuantity - @ExcludedSignedQuantity;
    -- Narrow the aggregates before subtraction to retain four decimal places.
    SET @FinancialReconciliationDifference =
        CONVERT(DECIMAL(28,4), @RawSignedAmount)
        - CONVERT(DECIMAL(28,4), @CleanSignedAmount)
        - CONVERT(DECIMAL(28,4), @ExcludedSignedAmount);

    IF @RawSignedQuantity <> @ExpectedRawQuantity
       OR @RawSignedAmount <> @ExpectedRawAmount
       OR @CleanSignedQuantity <> @ExpectedCleanQuantity
       OR @CleanSignedAmount <> @ExpectedCleanAmount
       OR @ExcludedSignedQuantity <> @ExpectedExcludedQuantity
       OR @ExcludedSignedAmount <> @ExpectedExcludedAmount
       OR @RecordReconciliationDifference <> 0
       OR @QuantityReconciliationDifference <> 0
       OR @FinancialReconciliationDifference <> 0
    BEGIN
        ;THROW 51107, N'Raw-to-clean financial or quantity reconciliation failed.', 1;
    END;

    -- ========================================================================
    -- Step B: Recalculate global IQR statistics using deduplicated potential
    -- sales only. Retain eight decimal places for interpolated thresholds.
    -- The Phase 2 values are comparison baselines, not gates.
    -- ========================================================================
    SELECT
        @PotentialSaleCount = COUNT_BIG(*),
        @PotentialSaleAmount = SUM([signed_line_amount])
    FROM [clean].[retail_transactions]
    WHERE [transaction_category] = 'potential_sale';

    IF @PotentialSaleCount = 0 OR @PotentialSaleAmount <= 0
    BEGIN
        ;THROW 51108, N'No positive-value potential-sale population is available for IQR analysis.', 1;
    END;

    ;WITH potential_sales AS
    (
        SELECT [quantity], [unit_price]
        FROM [clean].[retail_transactions]
        WHERE [transaction_category] = 'potential_sale'
    ),
    percentile_values AS
    (
        SELECT
            CONVERT
            (
                DECIMAL(18,8),
                PERCENTILE_CONT(0.25)
                    WITHIN GROUP (ORDER BY [quantity]) OVER ()
            ) AS [quantity_q1],
            CONVERT
            (
                DECIMAL(18,8),
                PERCENTILE_CONT(0.50)
                    WITHIN GROUP (ORDER BY [quantity]) OVER ()
            ) AS [quantity_median],
            CONVERT
            (
                DECIMAL(18,8),
                PERCENTILE_CONT(0.75)
                    WITHIN GROUP (ORDER BY [quantity]) OVER ()
            ) AS [quantity_q3],
            CONVERT
            (
                DECIMAL(18,8),
                PERCENTILE_CONT(0.25)
                    WITHIN GROUP (ORDER BY [unit_price]) OVER ()
            ) AS [price_q1],
            CONVERT
            (
                DECIMAL(18,8),
                PERCENTILE_CONT(0.50)
                    WITHIN GROUP (ORDER BY [unit_price]) OVER ()
            ) AS [price_median],
            CONVERT
            (
                DECIMAL(18,8),
                PERCENTILE_CONT(0.75)
                    WITHIN GROUP (ORDER BY [unit_price]) OVER ()
            ) AS [price_q3]
        FROM potential_sales
    ),
    quartiles AS
    (
        SELECT
            MIN([quantity_q1]) AS [quantity_q1],
            MIN([quantity_median]) AS [quantity_median],
            MIN([quantity_q3]) AS [quantity_q3],
            MIN([price_q1]) AS [price_q1],
            MIN([price_median]) AS [price_median],
            MIN([price_q3]) AS [price_q3]
        FROM percentile_values
    ),
    interquartile_ranges AS
    (
        SELECT
            q.*,
            q.[quantity_q3] - q.[quantity_q1] AS [quantity_iqr],
            q.[price_q3] - q.[price_q1] AS [price_iqr]
        FROM quartiles AS q
    )
    SELECT
        [quantity_q1],
        [quantity_median],
        [quantity_q3],
        [quantity_iqr],
        CONVERT
        (
            DECIMAL(18,8),
            [quantity_q1] - CONVERT(DECIMAL(2,1), 1.5) * [quantity_iqr]
        ) AS [quantity_lower_bound],
        CONVERT
        (
            DECIMAL(18,8),
            [quantity_q3] + CONVERT(DECIMAL(2,1), 1.5) * [quantity_iqr]
        ) AS [quantity_upper_bound],
        [price_q1],
        [price_median],
        [price_q3],
        [price_iqr],
        CONVERT
        (
            DECIMAL(18,8),
            [price_q1] - CONVERT(DECIMAL(2,1), 1.5) * [price_iqr]
        ) AS [price_lower_bound],
        CONVERT
        (
            DECIMAL(18,8),
            [price_q3] + CONVERT(DECIMAL(2,1), 1.5) * [price_iqr]
        ) AS [price_upper_bound]
    INTO [#IqrThresholds]
    FROM interquartile_ranges;

    -- Build a directly comparable table: current deduplicated thresholds versus
    -- the Phase 2 raw-data baseline.
    CREATE TABLE [#IqrThresholdComparison]
    (
        [sort_order] INT NOT NULL,
        [statistic] VARCHAR(20) NOT NULL,
        [quantity_current] DECIMAL(18,8) NOT NULL,
        [quantity_phase2_raw] DECIMAL(18,8) NOT NULL,
        [quantity_change] DECIMAL(18,8) NOT NULL,
        [unit_price_current] DECIMAL(18,8) NOT NULL,
        [unit_price_phase2_raw] DECIMAL(18,8) NOT NULL,
        [unit_price_change] DECIMAL(18,8) NOT NULL
    );

    INSERT INTO [#IqrThresholdComparison]
    (
        [sort_order],
        [statistic],
        [quantity_current],
        [quantity_phase2_raw],
        [quantity_change],
        [unit_price_current],
        [unit_price_phase2_raw],
        [unit_price_change]
    )
    SELECT
        v.[sort_order],
        v.[statistic],
        v.[quantity_current],
        v.[quantity_phase2_raw],
        v.[quantity_current] - v.[quantity_phase2_raw],
        v.[unit_price_current],
        v.[unit_price_phase2_raw],
        v.[unit_price_current] - v.[unit_price_phase2_raw]
    FROM [#IqrThresholds] AS t
    CROSS APPLY
    (
        VALUES
            (1, 'Q1',          t.[quantity_q1],          CONVERT(DECIMAL(18,8), 1.0000),  t.[price_q1],          CONVERT(DECIMAL(18,8), 1.2500)),
            (2, 'Median',      t.[quantity_median],      CONVERT(DECIMAL(18,8), 3.0000),  t.[price_median],      CONVERT(DECIMAL(18,8), 2.1000)),
            (3, 'Q3',          t.[quantity_q3],          CONVERT(DECIMAL(18,8), 10.0000), t.[price_q3],          CONVERT(DECIMAL(18,8), 4.1300)),
            (4, 'IQR',         t.[quantity_iqr],         CONVERT(DECIMAL(18,8), 9.0000),  t.[price_iqr],         CONVERT(DECIMAL(18,8), 2.8800)),
            (5, 'Lower bound', t.[quantity_lower_bound], CONVERT(DECIMAL(18,8), -12.5000),t.[price_lower_bound], CONVERT(DECIMAL(18,8), -3.0700)),
            (6, 'Upper bound', t.[quantity_upper_bound], CONVERT(DECIMAL(18,8), 23.5000), t.[price_upper_bound], CONVERT(DECIMAL(18,8), 8.4500))
    ) AS v
    (
        [sort_order],
        [statistic],
        [quantity_current],
        [quantity_phase2_raw],
        [unit_price_current],
        [unit_price_phase2_raw]
    );

    -- ========================================================================
    -- Step C: Set both flags on potential sales; explicitly NULL them elsewhere.
    -- The comparison is strict, so values exactly on a bound are not outliers.
    -- ========================================================================
    -- Audit versions remain P3.2 because they describe deduplication decisions;
    -- transaction rows advance to P3.3 for their newly assessed IQR flags.
    UPDATE c
    SET
        [quantity_outlier_flag] =
            CASE
                WHEN c.[transaction_category] <> 'potential_sale' THEN NULL
                WHEN c.[quantity] < t.[quantity_lower_bound]
                  OR c.[quantity] > t.[quantity_upper_bound] THEN 1
                ELSE 0
            END,
        [price_outlier_flag] =
            CASE
                WHEN c.[transaction_category] <> 'potential_sale' THEN NULL
                WHEN c.[unit_price] < t.[price_lower_bound]
                  OR c.[unit_price] > t.[price_upper_bound] THEN 1
                ELSE 0
            END,
        [cleaning_rule_version] = @CurrentRuleVersion,
        [processed_at] = SYSUTCDATETIME()
    FROM [clean].[retail_transactions] AS c
    CROSS JOIN [#IqrThresholds] AS t
    WHERE CONVERT(VARBINARY(20), c.[cleaning_rule_version])
              <> CONVERT(VARBINARY(20), @CurrentRuleVersion)
       OR
       (
           c.[transaction_category] = 'potential_sale'
           AND
           (
               c.[quantity_outlier_flag] IS NULL
               OR c.[quantity_outlier_flag] <>
                  CASE
                      WHEN c.[quantity] < t.[quantity_lower_bound]
                        OR c.[quantity] > t.[quantity_upper_bound] THEN 1
                      ELSE 0
                  END
               OR c.[price_outlier_flag] IS NULL
               OR c.[price_outlier_flag] <>
                  CASE
                      WHEN c.[unit_price] < t.[price_lower_bound]
                        OR c.[unit_price] > t.[price_upper_bound] THEN 1
                      ELSE 0
                  END
           )
       )
       OR
       (
           c.[transaction_category] <> 'potential_sale'
           AND
           (
               c.[quantity_outlier_flag] IS NOT NULL
               OR c.[price_outlier_flag] IS NOT NULL
           )
       );

    SET @UpdatedRecordCount = @@ROWCOUNT;

    -- ========================================================================
    -- Step D: Summarise classification and anomaly impact after the update.
    -- ========================================================================
    SELECT
        @UnclassifiedPotentialSales = COUNT_BIG
        (
            CASE
                WHEN [quantity_outlier_flag] IS NULL
                  OR [price_outlier_flag] IS NULL
                THEN 1
            END
        )
    FROM [clean].[retail_transactions]
    WHERE [transaction_category] = 'potential_sale';

    SELECT @FlagsOutsidePopulation = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE [transaction_category] <> 'potential_sale'
      AND
      (
          [quantity_outlier_flag] IS NOT NULL
          OR [price_outlier_flag] IS NOT NULL
      );

    SELECT @PositiveEligibilityCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE [is_sales_eligible] = 1
       OR [is_cancellation_eligible] = 1
       OR [is_customer_kpi_eligible] = 1;

    SELECT
        @CurrentOutlierRecords = COUNT_BIG
        (
            CASE
                WHEN [quantity_outlier_flag] = 1
                  OR [price_outlier_flag] = 1
                THEN 1
            END
        ),
        @CurrentOutlierAmount = SUM
        (
            CASE
                WHEN [quantity_outlier_flag] = 1
                  OR [price_outlier_flag] = 1
                THEN [signed_line_amount]
                ELSE CONVERT(DECIMAL(32,4), 0)
            END
        )
    FROM [clean].[retail_transactions]
    WHERE [transaction_category] = 'potential_sale';

    SET @CurrentOutlierRecordPct =
        CONVERT(DECIMAL(10,2), 100.0 * @CurrentOutlierRecords
            / NULLIF(@PotentialSaleCount, 0));
    SET @CurrentOutlierAmountPct =
        CONVERT
        (
            DECIMAL(10,2),
            100.0 * CONVERT(DECIMAL(28,4), @CurrentOutlierAmount)
                / NULLIF(CONVERT(DECIMAL(28,4), @PotentialSaleAmount), 0)
        );

    CREATE TABLE [#ClassificationSummary]
    (
        [sort_order] INT NOT NULL,
        [transaction_category] VARCHAR(40) NOT NULL,
        [record_count] BIGINT NOT NULL,
        [distinct_invoices] BIGINT NOT NULL,
        [signed_quantity] BIGINT NOT NULL,
        [signed_amount] DECIMAL(38,4) NOT NULL,
        [retained_record_pct] DECIMAL(10,2) NOT NULL
    );

    ;WITH category_names AS
    (
        SELECT [transaction_category], [sort_order]
        FROM
        (
            VALUES
                ('potential_sale', 1),
                ('potential_cancellation', 2),
                ('zero_price_positive_quantity', 3),
                ('zero_price_negative_quantity', 4),
                ('negative_price', 5),
                ('positive_quantity_cancellation', 6),
                ('negative_quantity_non_cancellation', 7),
                ('other', 8)
        ) AS categories([transaction_category], [sort_order])
    ),
    category_totals AS
    (
        SELECT
            [transaction_category],
            COUNT_BIG(*) AS [record_count],
            COUNT(DISTINCT [invoice_key]) AS [distinct_invoices],
            SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
            SUM([signed_line_amount]) AS [signed_amount]
        FROM [clean].[retail_transactions]
        GROUP BY [transaction_category]
    )
    INSERT INTO [#ClassificationSummary]
    (
        [sort_order],
        [transaction_category],
        [record_count],
        [distinct_invoices],
        [signed_quantity],
        [signed_amount],
        [retained_record_pct]
    )
    SELECT
        n.[sort_order],
        n.[transaction_category],
        COALESCE(t.[record_count], 0),
        COALESCE(t.[distinct_invoices], 0),
        COALESCE(t.[signed_quantity], 0),
        COALESCE(t.[signed_amount], CONVERT(DECIMAL(38,4), 0)),
        CONVERT
        (
            DECIMAL(10,2),
            100.0 * COALESCE(t.[record_count], 0)
                / NULLIF(@CleanRecordCount, 0)
        )
    FROM category_names AS n
    LEFT JOIN category_totals AS t
        ON t.[transaction_category] = n.[transaction_category];

    INSERT INTO [#ClassificationSummary]
    (
        [sort_order],
        [transaction_category],
        [record_count],
        [distinct_invoices],
        [signed_quantity],
        [signed_amount],
        [retained_record_pct]
    )
    SELECT
        99,
        'TOTAL',
        COUNT_BIG(*),
        COUNT(DISTINCT [invoice_key]),
        SUM(CONVERT(BIGINT, [quantity])),
        SUM([signed_line_amount]),
        CONVERT(DECIMAL(10,2), 100.00)
    FROM [clean].[retail_transactions];

    CREATE TABLE [#OutlierDistribution]
    (
        [sort_order] INT NOT NULL,
        [outlier_classification] NVARCHAR(30) NOT NULL,
        [records] BIGINT NOT NULL,
        [record_pct] DECIMAL(10,2) NOT NULL,
        [signed_amount] DECIMAL(38,4) NOT NULL,
        [amount_pct] DECIMAL(10,2) NOT NULL
    );

    ;WITH category_names AS
    (
        SELECT [outlier_classification], [quantity_flag], [price_flag], [sort_order]
        FROM
        (
            VALUES
                (N'Neither outlier', 0, 0, 1),
                (N'Quantity only',   1, 0, 2),
                (N'Price only',      0, 1, 3),
                (N'Both',            1, 1, 4)
        ) AS categories
        (
            [outlier_classification],
            [quantity_flag],
            [price_flag],
            [sort_order]
        )
    ),
    category_totals AS
    (
        SELECT
            [quantity_outlier_flag],
            [price_outlier_flag],
            COUNT_BIG(*) AS [records],
            SUM([signed_line_amount]) AS [signed_amount]
        FROM [clean].[retail_transactions]
        WHERE [transaction_category] = 'potential_sale'
        GROUP BY [quantity_outlier_flag], [price_outlier_flag]
    )
    INSERT INTO [#OutlierDistribution]
    (
        [sort_order],
        [outlier_classification],
        [records],
        [record_pct],
        [signed_amount],
        [amount_pct]
    )
    SELECT
        n.[sort_order],
        n.[outlier_classification],
        COALESCE(t.[records], 0),
        CONVERT
        (
            DECIMAL(10,2),
            100.0 * COALESCE(t.[records], 0) / NULLIF(@PotentialSaleCount, 0)
        ),
        COALESCE(t.[signed_amount], CONVERT(DECIMAL(38,4), 0)),
        CONVERT
        (
            DECIMAL(10,2),
            100.0
                * CONVERT
                  (
                      DECIMAL(28,4),
                      COALESCE(t.[signed_amount], CONVERT(DECIMAL(38,4), 0))
                  )
                / NULLIF(CONVERT(DECIMAL(28,4), @PotentialSaleAmount), 0)
        )
    FROM category_names AS n
    LEFT JOIN category_totals AS t
        ON t.[quantity_outlier_flag] = n.[quantity_flag]
       AND t.[price_outlier_flag] = n.[price_flag];

    INSERT INTO [#OutlierDistribution]
    (
        [sort_order],
        [outlier_classification],
        [records],
        [record_pct],
        [signed_amount],
        [amount_pct]
    )
    VALUES
    (
        99,
        N'Total',
        @PotentialSaleCount,
        100.00,
        @PotentialSaleAmount,
        100.00
    );

    SELECT
        @ClassificationSummaryRecordCount = SUM([record_count]),
        @ClassificationSummaryQuantity = SUM([signed_quantity]),
        @ClassificationSummaryAmount = SUM([signed_amount])
    FROM [#ClassificationSummary]
    WHERE [sort_order] < 99;

    SELECT
        @OutlierDistributionRecordCount = SUM([records]),
        @OutlierDistributionAmount = SUM([signed_amount])
    FROM [#OutlierDistribution]
    WHERE [sort_order] < 99;

    -- ========================================================================
    -- Step E: Final integrity and reconciliation gates. No eligibility bit is
    -- enabled in this task; later KPI rules decide that in Task 3.5.
    -- ========================================================================
    SELECT @RuleVersionMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE CONVERT(VARBINARY(20), [cleaning_rule_version])
        <> CONVERT(VARBINARY(20), @CurrentRuleVersion);

    -- Independently validate persisted flags against the calculated thresholds.
    -- Use an in-range predicate, including both endpoints, as the control.
    SELECT @OutlierFlagMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions] AS c
    CROSS JOIN [#IqrThresholds] AS t
    WHERE c.[transaction_category] = 'potential_sale'
      AND
      (
          c.[quantity_outlier_flag] IS NULL
          OR c.[price_outlier_flag] IS NULL
          OR c.[quantity_outlier_flag] <>
              CASE WHEN c.[quantity] BETWEEN t.[quantity_lower_bound]
                                            AND t.[quantity_upper_bound]
                   THEN 0 ELSE 1 END
          OR c.[price_outlier_flag] <>
              CASE WHEN c.[unit_price] BETWEEN t.[price_lower_bound]
                                              AND t.[price_upper_bound]
                   THEN 0 ELSE 1 END
      );

    -- Re-read persisted clean totals after UPDATE, not the pre-update values.
    SELECT
        @PostUpdateCleanRecordCount = COUNT_BIG(*),
        @PostUpdateCleanSignedQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @PostUpdateCleanSignedAmount = SUM([signed_line_amount])
    FROM [clean].[retail_transactions];

    IF @PostUpdateCleanRecordCount <> @CleanRecordCount
       OR @PostUpdateCleanSignedQuantity IS NULL
       OR @PostUpdateCleanSignedAmount IS NULL
       OR @PostUpdateCleanSignedQuantity <> @CleanSignedQuantity
       OR @PostUpdateCleanSignedAmount <> @CleanSignedAmount
    BEGIN
        ;THROW 51110, N'Post-update clean counts, quantity or signed amount changed.', 1;
    END;

    -- Recalculate the reconciliation differences using post-update totals.
    SET @RecordReconciliationDifference =
        @RawRecordCount - @PostUpdateCleanRecordCount - @ExcludedRecordCount;
    SET @QuantityReconciliationDifference =
        @RawSignedQuantity - @PostUpdateCleanSignedQuantity - @ExcludedSignedQuantity;
    SET @FinancialReconciliationDifference =
        CONVERT(DECIMAL(28,4), @RawSignedAmount)
        - CONVERT(DECIMAL(28,4), @PostUpdateCleanSignedAmount)
        - CONVERT(DECIMAL(28,4), @ExcludedSignedAmount);

    IF @ClassificationMismatchCount <> 0
       OR @OutlierFlagMismatchCount <> 0
       OR @UnclassifiedPotentialSales <> 0
       OR @FlagsOutsidePopulation <> 0
       OR @PositiveEligibilityCount <> 0
       OR @RuleVersionMismatchCount <> 0
       OR @MappingVersionMismatchCount <> 0
       OR @ClassificationSummaryRecordCount <> @CleanRecordCount
       OR @ClassificationSummaryQuantity <> @CleanSignedQuantity
       OR @ClassificationSummaryAmount <> @CleanSignedAmount
       OR @OutlierDistributionRecordCount <> @PotentialSaleCount
       OR @OutlierDistributionAmount <> @PotentialSaleAmount
       OR @RecordReconciliationDifference <> 0
       OR @QuantityReconciliationDifference <> 0
       OR @FinancialReconciliationDifference <> 0
       OR @CleanSignedQuantity <> @ExpectedCleanQuantity
       OR @CleanSignedAmount <> @ExpectedCleanAmount
    BEGIN
        ;THROW 51109, N'Transaction classification, outlier flags, eligibility, versioning, or reconciliation failed.', 1;
    END;

    COMMIT TRANSACTION;

    -- Results are emitted only after the update and all validation gates commit.
    SELECT
        [statistic],
        [quantity_current],
        [quantity_phase2_raw],
        [quantity_change],
        [unit_price_current],
        [unit_price_phase2_raw],
        [unit_price_change]
    FROM [#IqrThresholdComparison]
    ORDER BY [sort_order];

    SELECT
        [transaction_category],
        [record_count],
        [distinct_invoices],
        [signed_quantity],
        [signed_amount],
        [retained_record_pct]
    FROM [#ClassificationSummary]
    ORDER BY [sort_order];

    SELECT
        [outlier_classification],
        [records],
        [record_pct],
        [signed_amount],
        [amount_pct]
    FROM [#OutlierDistribution]
    ORDER BY [sort_order];

    -- Positive deltas mean the deduplicated dataset has more outliers/value
    -- than the Phase 2 raw-data baseline; negative deltas mean less.
    SELECT
        CONVERT(BIGINT, 192091) AS [phase2_raw_outlier_records],
        @CurrentOutlierRecords AS [deduplicated_outlier_records],
        @CurrentOutlierRecords - CONVERT(BIGINT, 192091) AS [record_delta],
        CONVERT(DECIMAL(10,2), 18.44) AS [phase2_raw_outlier_record_pct],
        @CurrentOutlierRecordPct AS [deduplicated_outlier_record_pct],
        @CurrentOutlierRecordPct - CONVERT(DECIMAL(10,2), 18.44)
            AS [record_percentage_point_delta],
        CONVERT(DECIMAL(28,4), 11796198.1100) AS [phase2_raw_outlier_amount],
        CONVERT(DECIMAL(28,4), @CurrentOutlierAmount)
            AS [deduplicated_outlier_amount],
        CONVERT(DECIMAL(28,4), @CurrentOutlierAmount)
            - CONVERT(DECIMAL(28,4), 11796198.1100) AS [amount_delta],
        CONVERT(DECIMAL(10,2), 56.25) AS [phase2_raw_outlier_amount_pct],
        @CurrentOutlierAmountPct AS [deduplicated_outlier_amount_pct],
        @CurrentOutlierAmountPct - CONVERT(DECIMAL(10,2), 56.25)
            AS [amount_percentage_point_delta];

    SELECT
        @RawRecordCount AS [raw_records],
        @PostUpdateCleanRecordCount AS [clean_records],
        @AuditRecordCount AS [audit_records],
        @ExcludedRecordCount AS [excluded_records],
        @AuditCleanMismatchCount AS [audit_clean_mismatches],
        @AuditRuleVersionMismatchCount AS [audit_rule_version_mismatches],
        @MappingVersionMismatchCount AS [mapping_version_mismatches],
        @ClassificationMismatchCount AS [classification_mismatches],
        @UnclassifiedPotentialSales AS [unclassified_potential_sales],
        @FlagsOutsidePopulation AS [outlier_flags_outside_population],
        @OutlierFlagMismatchCount AS [outlier_flag_mismatches],
        @PositiveEligibilityCount AS [positive_eligibility_flags],
        @PotentialSaleCount AS [potential_sale_records],
        @ClassificationSummaryRecordCount AS [classified_summary_records],
        @OutlierDistributionRecordCount AS [outlier_distribution_records],
        @PostUpdateCleanSignedQuantity AS [clean_signed_quantity],
        @PostUpdateCleanSignedAmount AS [clean_signed_amount],
        @RecordReconciliationDifference AS [record_reconciliation_difference],
        @QuantityReconciliationDifference AS [quantity_reconciliation_difference],
        @FinancialReconciliationDifference AS [financial_reconciliation_difference],
        @RuleVersionMismatchCount AS [clean_rule_version_mismatches],
        @UpdatedRecordCount AS [rows_updated],
        @PreviousRuleVersion AS [audit_deduplication_rule_version],
        @CurrentRuleVersion AS [clean_rule_version];
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0
    BEGIN
        ROLLBACK TRANSACTION;
    END;

    THROW;
END CATCH;
GO
