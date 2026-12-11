-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 3.5, Stage 4: Apply analytical eligibility flags
-- Database: EcommerceAnalytics (SQL Server 2019+)
-- Transactional and idempotent; run during a maintenance window.
-- Raw, audit and mapping tables are read-only. Classification, outlier and
-- deduplication decisions remain unchanged.
-- ============================================================================
USE [EcommerceAnalytics];
GO

-- Do not commit or roll back a transaction owned by the caller.
IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR(
        N'An existing transaction is active. Run Stage 4 in a fresh session.',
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

DROP TABLE IF EXISTS #ProposedEligibility;

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @ApplicationLockResult INT;
    EXEC @ApplicationLockResult = sys.sp_getapplock
        @Resource = N'clean.analytical_eligibility',
        @LockMode = N'Exclusive',
        @LockOwner = N'Transaction',
        @LockTimeout = 0;

    IF @ApplicationLockResult < 0
    BEGIN
        ;THROW 51500, N'Another analytical-eligibility run is active.', 1;
    END;

    IF DB_NAME() <> N'EcommerceAnalytics'
    BEGIN
        ;THROW 51501, N'Run Stage 4 in EcommerceAnalytics.', 1;
    END;

    IF OBJECT_ID(N'raw.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.product_mapping', N'U') IS NULL
       OR OBJECT_ID(N'clean.country_mapping', N'U') IS NULL
       OR OBJECT_ID(N'clean.transaction_audit', N'U') IS NULL
    BEGIN
        ;THROW 51502, N'Required raw or clean-layer tables are missing.', 1;
    END;

    DECLARE @PreviousCleaningRuleVersion VARCHAR(20) = 'P3.4-Mapping-v1',
            @CurrentCleaningRuleVersion VARCHAR(20) = 'P3.5-Eligibility-v1',
            @ProductMappingVersion VARCHAR(20) = 'P3.4-Product-v1',
            @CountryMappingVersion VARCHAR(20) = 'P3.4-Country-v1',
            @AuditRuleVersion VARCHAR(20) = 'P3.2-ScenarioB-v1',
            @RunAt DATETIME2(3), @RowsUpdated BIGINT,
            @ExpectedRowsToUpdate BIGINT;

    -- Hold the clean table exclusively and the mapping tables in shared mode
    -- until commit. A dedicated maintenance session is required.
    ;WITH invoice_formats AS
    (
        SELECT
            t.[raw_transaction_id], t.[invoice], t.[invoice_key],
            t.[stock_code], t.[stock_code_key],
            t.[source_country], t.[source_country_key], t.[customer_id],
            t.[invoice_date], t.[transaction_category], t.[quantity],
            t.[unit_price], t.[signed_line_amount],
            t.[quantity_outlier_flag], t.[price_outlier_flag],
            t.[product_mapping_version], t.[country_mapping_version],
            t.[cleaning_rule_version] AS [existing_cleaning_rule_version],
            t.[processed_at] AS [existing_processed_at],
            t.[is_sales_eligible] AS [existing_sales_eligible],
            t.[is_cancellation_eligible] AS [existing_cancellation_eligible],
            t.[is_customer_kpi_eligible] AS [existing_customer_kpi_eligible],
            CASE
                WHEN DATALENGTH(t.[invoice]) > 0
                 AND PATINDEX(N'%[^0-9]%',
                     (t.[invoice] + N'0') COLLATE Latin1_General_100_BIN2) = 0
                    THEN N'Numeric-only'
                WHEN UNICODE(LEFT(t.[invoice], 1)) = 67
                 AND DATALENGTH(t.[invoice]) > 2
                 AND PATINDEX(N'%[^0-9]%',
                     (SUBSTRING(t.[invoice], 2, 20) + N'0')
                         COLLATE Latin1_General_100_BIN2) = 0
                    THEN N'Uppercase C followed by digits'
                ELSE N'Other'
            END AS [invoice_format]
        FROM [clean].[retail_transactions] AS t WITH (TABLOCKX, HOLDLOCK)
    ),
    mapping_assessment AS
    (
        SELECT i.*,
            CASE WHEN CONVERT(VARBINARY(20), i.[product_mapping_version])
                         = CONVERT(VARBINARY(20), p.[mapping_version])
                   AND CONVERT(VARBINARY(20), i.[country_mapping_version])
                         = CONVERT(VARBINARY(20), c.[mapping_version])
                 THEN 1 ELSE 0 END AS [mapping_versions_match],
            CASE WHEN CONVERT(VARBINARY(24), p.[mapping_status])
                         = CONVERT(VARBINARY(24), N'reviewed')
                   AND p.[is_merchandise] = 1
                   AND CONVERT(VARBINARY(24), c.[mapping_status])
                         = CONVERT(VARBINARY(24), N'reviewed')
                 THEN 1 ELSE 0 END AS [reviewed_mapping_gate]
        FROM invoice_formats AS i
        LEFT JOIN [clean].[product_mapping] AS p WITH (TABLOCK, HOLDLOCK)
            ON p.[stock_code_key] = i.[stock_code_key]
        LEFT JOIN [clean].[country_mapping] AS c WITH (TABLOCK, HOLDLOCK)
            ON c.[source_country_key] = i.[source_country_key]
    ),
    financial_flags AS
    (
        SELECT m.*,
            CONVERT(BIT, CASE WHEN [mapping_versions_match] = 1
                              AND [reviewed_mapping_gate] = 1
                              AND [invoice_format] = N'Numeric-only'
                              AND CONVERT(VARBINARY(40), [transaction_category])
                                  = CONVERT(VARBINARY(40), 'potential_sale')
                         THEN 1 ELSE 0 END) AS [proposed_sales_eligible],
            CONVERT(BIT, CASE WHEN [mapping_versions_match] = 1
                              AND [reviewed_mapping_gate] = 1
                              AND [invoice_format] = N'Uppercase C followed by digits'
                              AND CONVERT(VARBINARY(40), [transaction_category])
                                  = CONVERT(VARBINARY(40), 'potential_cancellation')
                         THEN 1 ELSE 0 END) AS [proposed_cancellation_eligible]
        FROM mapping_assessment AS m
    ),
    proposed_flags AS
    (
        SELECT f.*,
            CONVERT(BIT, CASE WHEN [proposed_sales_eligible] = 1
                              AND [customer_id] IS NOT NULL
                         THEN 1 ELSE 0 END) AS [proposed_customer_kpi_eligible]
        FROM financial_flags AS f
    )
    SELECT p.*,
        CONVERT(BIT, CASE WHEN [existing_sales_eligible] <> [proposed_sales_eligible]
                           OR [existing_cancellation_eligible] <> [proposed_cancellation_eligible]
                           OR [existing_customer_kpi_eligible] <> [proposed_customer_kpi_eligible]
                           OR CONVERT(VARBINARY(20), [existing_cleaning_rule_version])
                               <> CONVERT(VARBINARY(20), @CurrentCleaningRuleVersion)
                      THEN 1 ELSE 0 END) AS [needs_update]
    INTO #ProposedEligibility
    FROM proposed_flags AS p;

    -- No unknown trigger side effects: this stage writes only to the clean
    -- transaction table. Review enabled triggers separately before proceeding.
    IF EXISTS (SELECT 1 FROM sys.triggers
               WHERE parent_id = OBJECT_ID(N'clean.retail_transactions')
                 AND is_disabled = 0)
        THROW 51505, N'Enabled triggers on clean transactions require review.', 1;

    CREATE UNIQUE CLUSTERED INDEX [IX_ProposedEligibility_raw_transaction_id]
        ON #ProposedEligibility ([raw_transaction_id]);

    IF EXISTS (SELECT 1 FROM #ProposedEligibility
               WHERE [mapping_versions_match] <> 1
                  OR CONVERT(VARBINARY(20), [existing_cleaning_rule_version]) NOT IN
                     (CONVERT(VARBINARY(20), @PreviousCleaningRuleVersion),
                      CONVERT(VARBINARY(20), @CurrentCleaningRuleVersion)))
        THROW 51506, N'Unsupported cleaning version or mapping mismatch.', 1;

    IF EXISTS (SELECT 1 FROM [clean].[product_mapping]
               WHERE CONVERT(VARBINARY(20), [mapping_version])
                   <> CONVERT(VARBINARY(20), @ProductMappingVersion))
       OR EXISTS (SELECT 1 FROM [clean].[country_mapping]
                  WHERE CONVERT(VARBINARY(20), [mapping_version])
                      <> CONVERT(VARBINARY(20), @CountryMappingVersion))
        THROW 51507, N'Unexpected product or country mapping version.', 1;

    -- Approved Stage 3 baseline. Distinct invoices/customers are per group;
    -- do not add them across groups.
    DECLARE @ExpectedEligibility TABLE
    (
        sales BIT, cancellation BIT, customer_kpi BIT,
        records BIGINT, invoices INT, known_customers INT,
        quantity BIGINT, amount DECIMAL(38,4),
        PRIMARY KEY (sales, cancellation, customer_kpi)
    );
    INSERT INTO @ExpectedEligibility VALUES
        (1, 0, 1, 788113, 36594, 5852, 10532207, 17123635.9970),
        (1, 0, 0, 226881, 2922,    0,   689656,  2575930.1300),
        (0, 1, 0,  17970, 7404, 2445,  -469867,  -719642.6600),
        (0, 0, 0,  11884,10839, 1206,  -310152,   -70161.3490);

    DECLARE @ActualEligibility TABLE
    (
        sales BIT, cancellation BIT, customer_kpi BIT,
        records BIGINT, invoices INT, known_customers INT,
        quantity BIGINT, amount DECIMAL(38,4),
        PRIMARY KEY (sales, cancellation, customer_kpi)
    );

    INSERT INTO @ActualEligibility
    SELECT [proposed_sales_eligible], [proposed_cancellation_eligible],
           [proposed_customer_kpi_eligible], COUNT_BIG(*),
           COUNT(DISTINCT [invoice_key]), COUNT(DISTINCT [customer_id]),
           SUM(CONVERT(BIGINT, [quantity])), SUM([signed_line_amount])
    FROM #ProposedEligibility
    GROUP BY [proposed_sales_eligible], [proposed_cancellation_eligible],
             [proposed_customer_kpi_eligible];

    IF EXISTS (SELECT * FROM @ActualEligibility EXCEPT SELECT * FROM @ExpectedEligibility)
       OR EXISTS (SELECT * FROM @ExpectedEligibility EXCEPT SELECT * FROM @ActualEligibility)
        THROW 51508, N'Proposed eligibility differs from approved Stage 3 baseline.', 1;

    -- Reuse one change decision for expected count, UPDATE and timestamp check.
    SELECT @ExpectedRowsToUpdate = COUNT_BIG(*)
    FROM #ProposedEligibility WHERE [needs_update] = 1;

    -- One common pre/post reconciliation block; all source tables are held
    -- under transaction-duration locks. Retain both control snapshots.
    DECLARE @Controls TABLE
    (
        pass_number TINYINT PRIMARY KEY,
        raw_records BIGINT, clean_records BIGINT, audit_records BIGINT,
        excluded_records BIGINT, outlier_records BIGINT,
        raw_quantity BIGINT, clean_quantity BIGINT, excluded_quantity BIGINT,
        raw_amount DECIMAL(38,4), clean_amount DECIMAL(38,4),
        excluded_amount DECIMAL(38,4), missing_audit BIGINT,
        audit_clean_mismatches BIGINT, audit_version_mismatches BIGINT,
        mapping_version_mismatches BIGINT
    );
    DECLARE @Pass TINYINT = 1,
            @RawCount BIGINT, @CleanCount BIGINT, @AuditCount BIGINT,
            @ExcludedCount BIGINT, @OutlierCount BIGINT,
            @RawQuantity BIGINT, @CleanQuantity BIGINT, @ExcludedQuantity BIGINT,
            @RawAmount DECIMAL(38,4), @CleanAmount DECIMAL(38,4),
            @ExcludedAmount DECIMAL(38,4), @MissingAudit BIGINT,
            @AuditCleanMismatch BIGINT, @AuditVersionMismatch BIGINT,
            @MappingMismatch BIGINT;

    WHILE @Pass <= 2
    BEGIN
        -- The raw/audit join also detects orphan audit rows; no source data
        -- are modified. Exact decimal multiplication retains four places.
        SELECT
            @RawCount = COUNT_BIG(r.[raw_transaction_id]),
            @AuditCount = COUNT_BIG(a.[raw_transaction_id]),
            @RawQuantity = SUM(CONVERT(BIGINT, r.[quantity])),
            @RawAmount = SUM(CONVERT(DECIMAL(19,0), r.[quantity]) * r.[unit_price]),
            @ExcludedCount = COUNT_BIG(CASE WHEN a.[disposition] = 'excluded' THEN 1 END),
            @ExcludedQuantity = SUM(CASE WHEN a.[disposition] = 'excluded'
                                         THEN CONVERT(BIGINT, r.[quantity]) ELSE CONVERT(BIGINT, 0) END),
            @ExcludedAmount = SUM(CASE WHEN a.[disposition] = 'excluded'
                                      THEN CONVERT(DECIMAL(19,0), r.[quantity]) * r.[unit_price]
                                      ELSE CONVERT(DECIMAL(32,4), 0) END),
            @MissingAudit = COUNT_BIG(CASE WHEN a.[raw_transaction_id] IS NULL
                                            OR r.[raw_transaction_id] IS NULL THEN 1 END),
            @AuditVersionMismatch = COUNT_BIG(CASE WHEN a.[raw_transaction_id] IS NOT NULL
                AND CONVERT(VARBINARY(20), a.[cleaning_rule_version])
                    <> CONVERT(VARBINARY(20), @AuditRuleVersion) THEN 1 END),
            @AuditCleanMismatch = COUNT_BIG(CASE
                WHEN (a.[disposition] = 'retained' AND t.[raw_transaction_id] IS NULL)
                  OR (a.[disposition] = 'excluded' AND t.[raw_transaction_id] IS NOT NULL)
                  OR (a.[disposition] IS NOT NULL AND a.[disposition] NOT IN ('retained', 'excluded'))
                  OR (a.[raw_transaction_id] IS NULL AND t.[raw_transaction_id] IS NOT NULL)
                THEN 1 END)
        FROM [raw].[retail_transactions] AS r WITH (TABLOCK, HOLDLOCK)
        FULL OUTER JOIN [clean].[transaction_audit] AS a WITH (TABLOCK, HOLDLOCK)
            ON a.[raw_transaction_id] = r.[raw_transaction_id]
        LEFT JOIN [clean].[retail_transactions] AS t
            ON t.[raw_transaction_id] = COALESCE(r.[raw_transaction_id], a.[raw_transaction_id]);

        SELECT @CleanCount = COUNT_BIG(*),
               @CleanQuantity = SUM(CONVERT(BIGINT, t.[quantity])),
               @CleanAmount = SUM(t.[signed_line_amount]),
               @OutlierCount = COUNT_BIG(CASE WHEN t.[quantity_outlier_flag] = 1
                                              OR t.[price_outlier_flag] = 1 THEN 1 END),
               @MappingMismatch = COUNT_BIG(CASE
                   WHEN p.[stock_code_key] IS NULL OR c.[source_country_key] IS NULL
                     OR CONVERT(VARBINARY(20), t.[product_mapping_version])
                        <> CONVERT(VARBINARY(20), p.[mapping_version])
                     OR CONVERT(VARBINARY(20), t.[country_mapping_version])
                        <> CONVERT(VARBINARY(20), c.[mapping_version]) THEN 1 END)
        FROM [clean].[retail_transactions] AS t
        LEFT JOIN [clean].[product_mapping] AS p ON p.[stock_code_key] = t.[stock_code_key]
        LEFT JOIN [clean].[country_mapping] AS c ON c.[source_country_key] = t.[source_country_key];

        INSERT INTO @Controls VALUES
        (@Pass, @RawCount, @CleanCount, @AuditCount, @ExcludedCount, @OutlierCount,
         @RawQuantity, @CleanQuantity, @ExcludedQuantity, @RawAmount, @CleanAmount,
         @ExcludedAmount, @MissingAudit, @AuditCleanMismatch, @AuditVersionMismatch,
         @MappingMismatch);

        IF @RawCount <> 1067371 OR @CleanCount <> 1044848
           OR @AuditCount <> 1067371 OR @ExcludedCount <> 22523
           OR @OutlierCount <> 132468 OR @RawQuantity <> 10608492
           OR @CleanQuantity <> 10441844 OR @ExcludedQuantity <> 166648
           OR @RawAmount <> 19287250.5680 OR @CleanAmount <> 18909762.1180
           OR @ExcludedAmount <> 377488.4500 OR @MissingAudit <> 0
           OR @AuditCleanMismatch <> 0 OR @AuditVersionMismatch <> 0
           OR @MappingMismatch <> 0
           OR @RawCount - @CleanCount - @ExcludedCount <> 0
           OR @RawQuantity - @CleanQuantity - @ExcludedQuantity <> 0
           OR CONVERT(DECIMAL(28,4), @RawAmount) - CONVERT(DECIMAL(28,4), @CleanAmount)
                - CONVERT(DECIMAL(28,4), @ExcludedAmount) <> 0
            THROW 51503, N'Pre/post reconciliation, audit, mapping or outlier validation failed.', 1;

        IF @Pass = 1
        BEGIN
            SET @RunAt = CONVERT(DATETIME2(3), SYSUTCDATETIME());
            UPDATE t SET
                [is_sales_eligible] = p.[proposed_sales_eligible],
                [is_cancellation_eligible] = p.[proposed_cancellation_eligible],
                [is_customer_kpi_eligible] = p.[proposed_customer_kpi_eligible],
                [cleaning_rule_version] = @CurrentCleaningRuleVersion,
                [processed_at] = @RunAt
            FROM [clean].[retail_transactions] AS t
            INNER JOIN #ProposedEligibility AS p ON p.[raw_transaction_id] = t.[raw_transaction_id]
            WHERE p.[needs_update] = 1;
            SET @RowsUpdated = ROWCOUNT_BIG();
            IF @RowsUpdated <> @ExpectedRowsToUpdate
                THROW 51509, N'Unexpected number of updated rows.', 1;
        END;
        SET @Pass += 1;
    END;

    -- One keyed comparison pass checks identity, all immutable clean fields,
    -- flags, version and timestamps. Nullable fields are compared null-safely.
    DECLARE @IdentityMismatch BIGINT, @EligibilityMismatch BIGINT,
            @RuleVersionMismatch BIGINT, @PreservedMismatch BIGINT,
            @TimestampMismatch BIGINT;
    SELECT
        @IdentityMismatch = COUNT_BIG(CASE WHEN t.[raw_transaction_id] IS NULL
                                              OR p.[raw_transaction_id] IS NULL THEN 1 END),
        @EligibilityMismatch = COUNT_BIG(CASE WHEN t.[is_sales_eligible] <> p.[proposed_sales_eligible]
             OR t.[is_cancellation_eligible] <> p.[proposed_cancellation_eligible]
             OR t.[is_customer_kpi_eligible] <> p.[proposed_customer_kpi_eligible] THEN 1 END),
        @RuleVersionMismatch = COUNT_BIG(CASE WHEN CONVERT(VARBINARY(20), t.[cleaning_rule_version])
                <> CONVERT(VARBINARY(20), @CurrentCleaningRuleVersion) THEN 1 END),
        @PreservedMismatch = COUNT_BIG(CASE WHEN
            CONVERT(VARBINARY(40), t.[invoice]) <> CONVERT(VARBINARY(40), p.[invoice])
            OR t.[invoice_key] <> p.[invoice_key]
            OR CONVERT(VARBINARY(40), t.[stock_code]) <> CONVERT(VARBINARY(40), p.[stock_code])
            OR t.[stock_code_key] <> p.[stock_code_key]
            OR CONVERT(VARBINARY(100), t.[source_country]) <> CONVERT(VARBINARY(100), p.[source_country])
            OR t.[source_country_key] <> p.[source_country_key]
            OR t.[customer_id] <> p.[customer_id]
            OR (t.[customer_id] IS NULL AND p.[customer_id] IS NOT NULL)
            OR (t.[customer_id] IS NOT NULL AND p.[customer_id] IS NULL)
            OR t.[invoice_date] <> p.[invoice_date]
            OR CONVERT(VARBINARY(40), t.[transaction_category]) <> CONVERT(VARBINARY(40), p.[transaction_category])
            OR t.[quantity] <> p.[quantity] OR t.[unit_price] <> p.[unit_price]
            OR t.[signed_line_amount] <> p.[signed_line_amount]
            OR ISNULL(CONVERT(INT, t.[quantity_outlier_flag]), -1) <> ISNULL(CONVERT(INT, p.[quantity_outlier_flag]), -1)
            OR ISNULL(CONVERT(INT, t.[price_outlier_flag]), -1) <> ISNULL(CONVERT(INT, p.[price_outlier_flag]), -1)
            OR CONVERT(VARBINARY(20), t.[product_mapping_version]) <> CONVERT(VARBINARY(20), p.[product_mapping_version])
            OR CONVERT(VARBINARY(20), t.[country_mapping_version]) <> CONVERT(VARBINARY(20), p.[country_mapping_version])
            THEN 1 END),
        @TimestampMismatch = COUNT_BIG(CASE WHEN t.[processed_at] <>
            CASE WHEN p.[needs_update] = 1 THEN @RunAt ELSE p.[existing_processed_at] END THEN 1 END)
    FROM [clean].[retail_transactions] AS t
    FULL OUTER JOIN #ProposedEligibility AS p ON p.[raw_transaction_id] = t.[raw_transaction_id];

    IF @IdentityMismatch <> 0 OR @EligibilityMismatch <> 0 OR @RuleVersionMismatch <> 0
       OR @PreservedMismatch <> 0 OR @TimestampMismatch <> 0
        THROW 51504, N'Persisted identity, eligibility, version, attribute or timestamp validation failed.', 1;

    -- Exact row-level equality to the validated proposal has been established.
    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    DROP TABLE IF EXISTS #ProposedEligibility;
    THROW;
END CATCH;

-- Reports are emitted only after a successful commit. All values below were
-- captured inside the transaction, rather than reread after releasing locks.
SELECT @RowsUpdated AS [rows_updated], @ExpectedRowsToUpdate AS [expected_rows_updated],
       @IdentityMismatch AS [identity_mismatches], @EligibilityMismatch AS [eligibility_flag_mismatches],
       @RuleVersionMismatch AS [cleaning_rule_version_mismatches],
       @PreservedMismatch AS [preserved_attribute_mismatches], @TimestampMismatch AS [processed_at_mismatches],
       @CurrentCleaningRuleVersion AS [cleaning_rule_version],
       @AuditRuleVersion AS [unchanged_audit_rule_version], @RunAt AS [run_timestamp_utc];

SELECT *, raw_records - clean_records - excluded_records AS [record_reconciliation_difference],
       raw_quantity - clean_quantity - excluded_quantity AS [quantity_reconciliation_difference],
       CONVERT(DECIMAL(28,4), raw_amount) - CONVERT(DECIMAL(28,4), clean_amount)
           - CONVERT(DECIMAL(28,4), excluded_amount) AS [financial_reconciliation_difference]
FROM @Controls ORDER BY pass_number;

SELECT sales AS [is_sales_eligible], cancellation AS [is_cancellation_eligible],
       customer_kpi AS [is_customer_kpi_eligible], records AS [transaction_count],
       invoices AS [distinct_invoices], known_customers AS [distinct_known_customers],
       quantity AS [signed_quantity], amount AS [signed_amount]
FROM @ActualEligibility ORDER BY sales DESC, cancellation DESC, customer_kpi DESC;

DROP TABLE IF EXISTS #ProposedEligibility;
GO
