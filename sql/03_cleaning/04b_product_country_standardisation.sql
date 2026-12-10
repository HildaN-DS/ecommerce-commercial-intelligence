-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 3.4b: Apply approved product and geographical mappings
-- Database: EcommerceAnalytics (SQL Server 2019+)
-- Prerequisites: Task 3.3 complete; Task 3.4a evidence reviewed.
-- Transactional implementation; safe unchanged reruns before Task 3.5.
-- Source attributes and deduplication audit decisions remain unchanged.
-- Merchandise classification is an analytical assumption, not catalogue verification.
-- ============================================================================
USE [EcommerceAnalytics];
GO

IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR(
        N'An existing transaction is active. Run Stage 2 in a fresh session.',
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

DROP TABLE IF EXISTS #ProductDescriptions;
DROP TABLE IF EXISTS #ApprovedNonMerchandise;
DROP TABLE IF EXISTS #ExplicitUnresolved;
DROP TABLE IF EXISTS #ApprovedFallbackMerchandise;
DROP TABLE IF EXISTS #ProductDecisions;
DROP TABLE IF EXISTS #CountryDecisions;

BEGIN TRY
    BEGIN TRANSACTION;

    DECLARE @ApplicationLockResult INT;
    EXEC @ApplicationLockResult = sys.sp_getapplock
        @Resource = N'clean.product_country_standardisation',
        @LockMode = N'Exclusive',
        @LockOwner = N'Transaction',
        @LockTimeout = 0;

    IF @ApplicationLockResult < 0
    BEGIN
        ;THROW 51400, N'Another product/country standardisation run is active.', 1;
    END;

    IF DB_NAME() <> N'EcommerceAnalytics'
    BEGIN
        ;THROW 51401, N'Run Stage 2 in EcommerceAnalytics.', 1;
    END;

    IF OBJECT_ID(N'raw.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.product_mapping', N'U') IS NULL
       OR OBJECT_ID(N'clean.country_mapping', N'U') IS NULL
       OR OBJECT_ID(N'clean.retail_transactions', N'U') IS NULL
       OR OBJECT_ID(N'clean.transaction_audit', N'U') IS NULL
       OR OBJECT_ID(N'clean.vw_retail_transactions', N'V') IS NULL
    BEGIN
        ;THROW 51402, N'Required raw or clean-layer objects are missing.', 1;
    END;

    DECLARE @ExpectedRawRecords BIGINT = 1067371;
    DECLARE @ExpectedCleanRecords BIGINT = 1044848;
    DECLARE @ExpectedAuditRecords BIGINT = 1067371;
    DECLARE @ExpectedExcludedRecords BIGINT = 22523;
    DECLARE @ExpectedProductCodes BIGINT = 5305;
    DECLARE @ExpectedCountryValues BIGINT = 43;
    DECLARE @ExpectedCleanQuantity BIGINT = 10441844;
    DECLARE @ExpectedExcludedQuantity BIGINT = 166648;
    DECLARE @ExpectedCleanAmount DECIMAL(38,4) = 18909762.1180;
    DECLARE @ExpectedExcludedAmount DECIMAL(38,4) = 377488.4500;
    DECLARE @ExpectedRawQuantity BIGINT = 10608492;
    DECLARE @ExpectedRawAmount DECIMAL(38,4) = 19287250.5680;
    DECLARE @ExpectedMerchandiseCodes BIGINT = 4908;
    DECLARE @ExpectedNonMerchandiseCodes BIGINT = 23;
    DECLARE @ExpectedUnresolvedCodes BIGINT = 374;
    DECLARE @ExpectedReviewedCodes BIGINT = 4931;
    DECLARE @ExpectedDescriptionConflicts BIGINT = 1232;
    DECLARE @ExpectedMissingDescriptions BIGINT = 355;
    DECLARE @ExpectedOutlierRecords BIGINT = 132468;
    DECLARE @PreviousProductMappingVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @ProductMappingVersion VARCHAR(20) = 'P3.4-Product-v1';
    DECLARE @PreviousCountryMappingVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @CountryMappingVersion VARCHAR(20) = 'P3.4-Country-v1';
    DECLARE @PreviousCleaningRuleVersion VARCHAR(20) = 'P3.3-Class-IQR-v1';
    DECLARE @CleaningRuleVersion VARCHAR(20) = 'P3.4-Mapping-v1';
    DECLARE @AuditRuleVersion VARCHAR(20) = 'P3.2-ScenarioB-v1';
    DECLARE @RunAt DATETIME2(3) = CONVERT(DATETIME2(3), SYSUTCDATETIME());

    DECLARE @RawRecordCount BIGINT;
    DECLARE @CleanRecordCount BIGINT;
    DECLARE @AuditRecordCount BIGINT;
    DECLARE @ExcludedRecordCount BIGINT;
    DECLARE @ProductMappingCount BIGINT;
    DECLARE @CountryMappingCount BIGINT;
    DECLARE @RawQuantity BIGINT;
    DECLARE @CleanQuantity BIGINT;
    DECLARE @ExcludedQuantity BIGINT;
    DECLARE @RawAmount DECIMAL(38,4);
    DECLARE @CleanAmount DECIMAL(38,4);
    DECLARE @ExcludedAmount DECIMAL(38,4);
    DECLARE @RecordReconciliationDifference BIGINT;
    DECLARE @QuantityReconciliationDifference BIGINT;
    DECLARE @FinancialReconciliationDifference DECIMAL(38,4);
    DECLARE @MissingAuditCount BIGINT;
    DECLARE @AuditCleanMismatchCount BIGINT;
    DECLARE @InvalidDuplicateReferenceCount BIGINT;
    DECLARE @RawAttributeMismatchCount BIGINT;
    DECLARE @VersionMismatchCount BIGINT;
    DECLARE @AuditVersionMismatchCount BIGINT;
    DECLARE @PositiveEligibilityCount BIGINT;
    DECLARE @OutlierFlagStateMismatchCount BIGINT;
    DECLARE @OutlierRecordCount BIGINT;
    DECLARE @ClassificationMismatchCount BIGINT;
    DECLARE @RetainedInvoiceCount BIGINT;
    DECLARE @RetainedKnownCustomerCount BIGINT;
    DECLARE @ProductMerchandiseCount BIGINT;
    DECLARE @ProductNonMerchandiseCount BIGINT;
    DECLARE @ProductUnresolvedCount BIGINT;
    DECLARE @ProductReviewedCount BIGINT;
    DECLARE @ProductUnreviewedCount BIGINT;
    DECLARE @ConsistentDescriptionCount BIGINT;
    DECLARE @DescriptionConflictCount BIGINT;
    DECLARE @MissingCanonicalDescriptionCount BIGINT;
    DECLARE @ProductCoverageMismatchCount BIGINT;
    DECLARE @CountryCoverageMismatchCount BIGINT;
    DECLARE @UnreviewedCountryCount BIGINT;
    DECLARE @ProductRowsUpdated BIGINT = 0;
    DECLARE @CountryRowsUpdated BIGINT = 0;
    DECLARE @TransactionRowsUpdated BIGINT = 0;
    DECLARE @ViewRecordCount BIGINT;

    -- Require the approved post-Task-3.3 data state. The accepted version
    -- alternatives allow a safe rerun after this transaction has committed.
    SELECT @RawRecordCount = COUNT_BIG(*)
    FROM [raw].[retail_transactions];

    SELECT
        @CleanRecordCount = COUNT_BIG(*),
        @CleanQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @CleanAmount = SUM([signed_line_amount])
    FROM [clean].[retail_transactions];

    SELECT
        @AuditRecordCount = COUNT_BIG(*),
        @ExcludedRecordCount = SUM
        (
            CASE WHEN [disposition] = 'excluded'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        )
    FROM [clean].[transaction_audit];

    SELECT @ProductMappingCount = COUNT_BIG(*)
    FROM [clean].[product_mapping];

    SELECT @CountryMappingCount = COUNT_BIG(*)
    FROM [clean].[country_mapping];

    IF @RawRecordCount <> @ExpectedRawRecords
       OR @CleanRecordCount <> @ExpectedCleanRecords
       OR @AuditRecordCount <> @ExpectedAuditRecords
       OR @ExcludedRecordCount <> @ExpectedExcludedRecords
       OR @ProductMappingCount <> @ExpectedProductCodes
       OR @CountryMappingCount <> @ExpectedCountryValues
       OR @CleanQuantity <> @ExpectedCleanQuantity
       OR @CleanAmount <> @ExpectedCleanAmount
    BEGIN
        ;THROW 51403, N'Raw, clean, audit, or mapping counts do not match the approved baseline.', 1;
    END;

    IF EXISTS
    (
        SELECT 1
        FROM [clean].[product_mapping]
        WHERE CONVERT(VARBINARY(20), [mapping_version]) NOT IN
        (
            CONVERT(VARBINARY(20), @PreviousProductMappingVersion),
            CONVERT(VARBINARY(20), @ProductMappingVersion)
        )
    )
       OR EXISTS
    (
        SELECT 1
        FROM [clean].[country_mapping]
        WHERE CONVERT(VARBINARY(20), [mapping_version]) NOT IN
        (
            CONVERT(VARBINARY(20), @PreviousCountryMappingVersion),
            CONVERT(VARBINARY(20), @CountryMappingVersion)
        )
    )
       OR EXISTS
    (
        SELECT 1
        FROM [clean].[retail_transactions]
        WHERE CONVERT(VARBINARY(20), [cleaning_rule_version]) NOT IN
        (
            CONVERT(VARBINARY(20), @PreviousCleaningRuleVersion),
            CONVERT(VARBINARY(20), @CleaningRuleVersion)
        )
           OR CONVERT(VARBINARY(20), [product_mapping_version]) NOT IN
        (
            CONVERT(VARBINARY(20), @PreviousProductMappingVersion),
            CONVERT(VARBINARY(20), @ProductMappingVersion)
        )
           OR CONVERT(VARBINARY(20), [country_mapping_version]) NOT IN
        (
            CONVERT(VARBINARY(20), @PreviousCountryMappingVersion),
            CONVERT(VARBINARY(20), @CountryMappingVersion)
        )
    )
    BEGIN
        ;THROW 51404, N'A later or unrecognised mapping/rule version exists. Refusing to overwrite it.', 1;
    END;

    SELECT @AuditVersionMismatchCount = COUNT_BIG(*)
    FROM [clean].[transaction_audit]
    WHERE CONVERT(VARBINARY(20), [cleaning_rule_version])
        <> CONVERT(VARBINARY(20), @AuditRuleVersion);

    SELECT @PositiveEligibilityCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE [is_sales_eligible] = 1
       OR [is_cancellation_eligible] = 1
       OR [is_customer_kpi_eligible] = 1;

    IF @AuditVersionMismatchCount <> 0 OR @PositiveEligibilityCount <> 0
    BEGIN
        ;THROW 51405, N'Task 3.2 audit version or disabled-eligibility precondition failed.', 1;
    END;

    SELECT
        @RawQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @RawAmount = SUM
        (
            CONVERT(DECIMAL(19,0), [quantity])
            * CONVERT(DECIMAL(12,4), [unit_price])
        )
    FROM [raw].[retail_transactions];

    SELECT
        @ExcludedQuantity = SUM(CONVERT(BIGINT, r.[quantity])),
        @ExcludedAmount = SUM
        (
            CONVERT(DECIMAL(19,0), r.[quantity])
            * CONVERT(DECIMAL(12,4), r.[unit_price])
        )
    FROM [clean].[transaction_audit] AS a
    INNER JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = a.[raw_transaction_id]
    WHERE a.[disposition] = 'excluded';

    SET @RecordReconciliationDifference =
        @RawRecordCount - @CleanRecordCount - @ExcludedRecordCount;
    SET @QuantityReconciliationDifference =
        @RawQuantity - @CleanQuantity - @ExcludedQuantity;
    SET @FinancialReconciliationDifference =
        CONVERT(DECIMAL(28,4), @RawAmount)
        - CONVERT(DECIMAL(28,4), @CleanAmount)
        - CONVERT(DECIMAL(28,4), @ExcludedAmount);

    IF @RawQuantity <> @ExpectedRawQuantity
       OR @RawAmount <> @ExpectedRawAmount
       OR @ExcludedQuantity <> @ExpectedExcludedQuantity
       OR @ExcludedAmount <> @ExpectedExcludedAmount
       OR @RecordReconciliationDifference <> 0
       OR @QuantityReconciliationDifference <> 0
       OR @FinancialReconciliationDifference <> 0
    BEGIN
        ;THROW 51406, N'Raw-to-clean count, quantity, or financial reconciliation failed.', 1;
    END;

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

    SELECT @InvalidDuplicateReferenceCount = COUNT_BIG(*)
    FROM [clean].[transaction_audit] AS a
    INNER JOIN [raw].[retail_transactions] AS excluded_raw
        ON excluded_raw.[raw_transaction_id] = a.[raw_transaction_id]
    LEFT JOIN [clean].[transaction_audit] AS retained_audit
        ON retained_audit.[raw_transaction_id]
            = a.[deduplicated_to_raw_transaction_id]
       AND retained_audit.[disposition] = 'retained'
    LEFT JOIN [raw].[retail_transactions] AS retained_raw
        ON retained_raw.[raw_transaction_id]
            = a.[deduplicated_to_raw_transaction_id]
    WHERE a.[reason_code] = 'excluded_cross_sheet_duplicate'
      AND
      (
          retained_audit.[raw_transaction_id] IS NULL
          OR retained_raw.[raw_transaction_id] IS NULL
          OR CONVERT(VARBINARY(40), excluded_raw.[invoice])
             <> CONVERT(VARBINARY(40), retained_raw.[invoice])
          OR CONVERT(VARBINARY(40), excluded_raw.[stock_code])
             <> CONVERT(VARBINARY(40), retained_raw.[stock_code])
          OR
          (
              excluded_raw.[description] IS NULL
              AND retained_raw.[description] IS NOT NULL
          )
          OR
          (
              excluded_raw.[description] IS NOT NULL
              AND retained_raw.[description] IS NULL
          )
          OR
          (
              excluded_raw.[description] IS NOT NULL
              AND retained_raw.[description] IS NOT NULL
              AND CONVERT(VARBINARY(200), excluded_raw.[description])
                  <> CONVERT(VARBINARY(200), retained_raw.[description])
          )
          OR excluded_raw.[quantity] <> retained_raw.[quantity]
          OR excluded_raw.[unit_price] <> retained_raw.[unit_price]
          OR excluded_raw.[invoice_date] <> retained_raw.[invoice_date]
          OR
          (
              excluded_raw.[customer_id] IS NULL
              AND retained_raw.[customer_id] IS NOT NULL
          )
          OR
          (
              excluded_raw.[customer_id] IS NOT NULL
              AND retained_raw.[customer_id] IS NULL
          )
          OR
          (
              excluded_raw.[customer_id] IS NOT NULL
              AND retained_raw.[customer_id] IS NOT NULL
              AND excluded_raw.[customer_id] <> retained_raw.[customer_id]
          )
          OR CONVERT(VARBINARY(100), excluded_raw.[country])
             <> CONVERT(VARBINARY(100), retained_raw.[country])
      );

    SELECT @RawAttributeMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions] AS c
    INNER JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = c.[raw_transaction_id]
    WHERE CONVERT(VARBINARY(40), c.[invoice])
              <> CONVERT(VARBINARY(40), r.[invoice])
       OR CONVERT(VARBINARY(40), c.[stock_code])
              <> CONVERT(VARBINARY(40), r.[stock_code])
       OR c.[quantity] <> r.[quantity]
       OR c.[unit_price] <> r.[unit_price]
       OR c.[invoice_date] <> r.[invoice_date]
       OR
       (
           c.[customer_id] IS NULL
           AND r.[customer_id] IS NOT NULL
       )
       OR
       (
           c.[customer_id] IS NOT NULL
           AND r.[customer_id] IS NULL
       )
       OR
       (
           c.[customer_id] IS NOT NULL
           AND r.[customer_id] IS NOT NULL
           AND c.[customer_id] <> r.[customer_id]
       )
       OR CONVERT(VARBINARY(100), c.[source_country])
              <> CONVERT(VARBINARY(100), r.[country]);

    IF @MissingAuditCount <> 0
       OR @AuditCleanMismatchCount <> 0
       OR @InvalidDuplicateReferenceCount <> 0
       OR @RawAttributeMismatchCount <> 0
    BEGIN
        ;THROW 51407, N'Audit lineage, duplicate references, or retained raw attributes failed validation.', 1;
    END;

    SELECT @ProductCoverageMismatchCount = COUNT_BIG(*)
    FROM
    (
        SELECT DISTINCT CONVERT(VARBINARY(40), [stock_code]) AS [stock_code_key]
        FROM [raw].[retail_transactions]
    ) AS source_codes
    FULL OUTER JOIN [clean].[product_mapping] AS p
        ON p.[stock_code_key] = source_codes.[stock_code_key]
    WHERE p.[stock_code_key] IS NULL
       OR source_codes.[stock_code_key] IS NULL;

    SELECT @CountryCoverageMismatchCount = COUNT_BIG(*)
    FROM
    (
        SELECT DISTINCT CONVERT(VARBINARY(100), [country]) AS [country_key]
        FROM [raw].[retail_transactions]
    ) AS source_countries
    FULL OUTER JOIN [clean].[country_mapping] AS c
        ON c.[source_country_key] = source_countries.[country_key]
    WHERE c.[source_country_key] IS NULL
       OR source_countries.[country_key] IS NULL;

    IF @ProductCoverageMismatchCount <> 0
       OR @CountryCoverageMismatchCount <> 0
    BEGIN
        ;THROW 51408, N'Exact source product or country mapping coverage is incomplete.', 1;
    END;

    -- Materialise canonical descriptions and exact conflict counts. Valid
    -- descriptions are ranked by potential-sale frequency, then all-retained
    -- frequency, with exact binary description keys as deterministic ties.
    CREATE TABLE #ProductDescriptions
    (
        [stock_code_key] VARBINARY(40) NOT NULL PRIMARY KEY,
        [canonical_description] NVARCHAR(100) NULL,
        [canonical_basis] VARCHAR(24) NULL,
        [has_description_conflict] BIT NOT NULL
    );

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
    description_quality AS
    (
        SELECT
            [stock_code_key],
            COUNT_BIG(*) AS [distinct_valid_description_count]
        FROM description_frequencies
        GROUP BY [stock_code_key]
    )
    INSERT INTO #ProductDescriptions
    (
        [stock_code_key],
        [canonical_description],
        [canonical_basis],
        [has_description_conflict]
    )
    SELECT
        p.[stock_code_key],
        ranked.[description],
        CASE
            WHEN ranked.[potential_sale_frequency] > 0
                THEN 'potential_sale'
            WHEN ranked.[description_rank] = 1
                THEN 'all_retained_fallback'
            ELSE NULL
        END,
        CONVERT
        (
            BIT,
            CASE WHEN COALESCE(quality.[distinct_valid_description_count], 0) > 1
                 THEN 1 ELSE 0 END
        )
    FROM [clean].[product_mapping] AS p
    LEFT JOIN ranked_descriptions AS ranked
        ON ranked.[stock_code_key] = p.[stock_code_key]
       AND ranked.[description_rank] = 1
    LEFT JOIN description_quality AS quality
        ON quality.[stock_code_key] = p.[stock_code_key];

    -- These are the approved exact-key decisions. The values are deliberately
    -- enumerated rather than inferred from stock-code formatting.
    CREATE TABLE #ApprovedNonMerchandise
    (
        [stock_code_key] VARBINARY(40) NOT NULL PRIMARY KEY,
        [product_category] NVARCHAR(40) NOT NULL,
        [mapping_notes] NVARCHAR(500) NOT NULL
    );

    INSERT INTO #ApprovedNonMerchandise
        ([stock_code_key], [product_category], [mapping_notes])
    VALUES
        (CONVERT(VARBINARY(40), N'DOT'), N'postage', N'DOTCOM postage service code.'),
        (CONVERT(VARBINARY(40), N'POST'), N'postage', N'Postage service code.'),
        (CONVERT(VARBINARY(40), N'C2'), N'postage', N'Carriage service code.'),
        (CONVERT(VARBINARY(40), N'23444'), N'postage', N'Approved exception: Next Day Carriage.'),
        (CONVERT(VARBINARY(40), N'AMAZONFEE'), N'fee', N'Amazon fee transaction code.'),
        (CONVERT(VARBINARY(40), N'BANK CHARGES'), N'fee', N'Bank charge transaction code.'),
        (CONVERT(VARBINARY(40), N'CRUK'), N'fee', N'CRUK commission fee code.'),
        (CONVERT(VARBINARY(40), N'23574'), N'fee', N'Approved exception: Packing Charge.'),
        (CONVERT(VARBINARY(40), N'D'), N'discount', N'Discount transaction code.'),
        (CONVERT(VARBINARY(40), N'B'), N'bad_debt', N'Bad debt transaction code.'),
        (CONVERT(VARBINARY(40), N'S'), N'sample', N'Sample transaction code.'),
        (CONVERT(VARBINARY(40), N'22016'), N'voucher', N'Approved voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_10'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_20'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_30'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_40'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_50'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_60'), N'voucher', N'Approved voucher code with no valid description.'),
        (CONVERT(VARBINARY(40), N'gift_0001_70'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_80'), N'voucher', N'Gift voucher product code.'),
        (CONVERT(VARBINARY(40), N'gift_0001_90'), N'voucher', N'Approved voucher code with no valid description.'),
        (CONVERT(VARBINARY(40), N'ADJUST'), N'adjustment', N'Approved financial adjustment code.'),
        (CONVERT(VARBINARY(40), N'ADJUST2'), N'adjustment', N'Approved financial adjustment code.');

    CREATE TABLE #ExplicitUnresolved
    (
        [stock_code_key] VARBINARY(40) NOT NULL PRIMARY KEY,
        [mapping_notes] NVARCHAR(500) NOT NULL
    );

    INSERT INTO #ExplicitUnresolved ([stock_code_key], [mapping_notes])
    VALUES
        (CONVERT(VARBINARY(40), N'M'), N'Manual/test transaction code; intentionally unresolved.'),
        (CONVERT(VARBINARY(40), N'm'), N'Manual/test transaction code; intentionally unresolved.'),
        (CONVERT(VARBINARY(40), N'TEST001'), N'Manual/test transaction code; intentionally unresolved.'),
        (CONVERT(VARBINARY(40), N'TEST002'), N'Manual/test transaction code; intentionally unresolved.'),
        (CONVERT(VARBINARY(40), N'15002'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'20852'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'21701'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'22126'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'23059'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'23595'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'35600A'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'35605A'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'35643'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'35956'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'35978'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'72038B'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'72732'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'72759'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'84641'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'DCGS0067'), N'Ambiguous fallback description; classification unresolved.'),
        (CONVERT(VARBINARY(40), N'DCGS0073'), N'Ambiguous fallback description; classification unresolved.');

    CREATE TABLE #ApprovedFallbackMerchandise
    (
        [stock_code_key] VARBINARY(40) NOT NULL PRIMARY KEY
    );

    INSERT INTO #ApprovedFallbackMerchandise ([stock_code_key])
    VALUES
        (CONVERT(VARBINARY(40), N'20779')),
        (CONVERT(VARBINARY(40), N'21053')),
        (CONVERT(VARBINARY(40), N'21254')),
        (CONVERT(VARBINARY(40), N'21315')),
        (CONVERT(VARBINARY(40), N'21346')),
        (CONVERT(VARBINARY(40), N'21766')),
        (CONVERT(VARBINARY(40), N'22003')),
        (CONVERT(VARBINARY(40), N'23001')),
        (CONVERT(VARBINARY(40), N'35001C')),
        (CONVERT(VARBINARY(40), N'35631B')),
        (CONVERT(VARBINARY(40), N'47567')),
        (CONVERT(VARBINARY(40), N'49031B')),
        (CONVERT(VARBINARY(40), N'79340P')),
        (CONVERT(VARBINARY(40), N'79340W')),
        (CONVERT(VARBINARY(40), N'85219'));

    IF (SELECT COUNT_BIG(*) FROM #ApprovedNonMerchandise) <> @ExpectedNonMerchandiseCodes
       OR (SELECT COUNT_BIG(*) FROM #ExplicitUnresolved) <> 21
       OR (SELECT COUNT_BIG(*) FROM #ApprovedFallbackMerchandise) <> 15
       OR EXISTS
       (
           SELECT 1
           FROM #ApprovedNonMerchandise AS x
           LEFT JOIN [clean].[product_mapping] AS p
               ON p.[stock_code_key] = x.[stock_code_key]
           WHERE p.[stock_code_key] IS NULL
       )
       OR EXISTS
       (
           SELECT 1
           FROM #ExplicitUnresolved AS x
           LEFT JOIN [clean].[product_mapping] AS p
               ON p.[stock_code_key] = x.[stock_code_key]
           WHERE p.[stock_code_key] IS NULL
       )
       OR EXISTS
       (
           SELECT 1
           FROM #ApprovedFallbackMerchandise AS x
           LEFT JOIN [clean].[product_mapping] AS p
               ON p.[stock_code_key] = x.[stock_code_key]
           WHERE p.[stock_code_key] IS NULL
       )
       OR EXISTS
       (
           SELECT 1
           FROM #ApprovedNonMerchandise AS n
           INNER JOIN #ExplicitUnresolved AS u
               ON u.[stock_code_key] = n.[stock_code_key]
       )
       OR EXISTS
       (
           SELECT 1
           FROM #ApprovedNonMerchandise AS n
           INNER JOIN #ApprovedFallbackMerchandise AS f
               ON f.[stock_code_key] = n.[stock_code_key]
       )
       OR EXISTS
       (
           SELECT 1
           FROM #ExplicitUnresolved AS u
           INNER JOIN #ApprovedFallbackMerchandise AS f
               ON f.[stock_code_key] = u.[stock_code_key]
       )
    BEGIN
        ;THROW 51409, N'An approved exact product decision is missing, duplicated, or contradictory.', 1;
    END;

    CREATE TABLE #ProductDecisions
    (
        [stock_code_key] VARBINARY(40) NOT NULL PRIMARY KEY,
        [canonical_description] NVARCHAR(100) NULL,
        [has_description_conflict] BIT NOT NULL,
        [product_category] NVARCHAR(40) NULL,
        [is_merchandise] BIT NULL,
        [mapping_status] NVARCHAR(12) NOT NULL,
        [mapping_notes] NVARCHAR(500) NOT NULL
    );

    INSERT INTO #ProductDecisions
    (
        [stock_code_key],
        [canonical_description],
        [has_description_conflict],
        [product_category],
        [is_merchandise],
        [mapping_status],
        [mapping_notes]
    )
    SELECT
        p.[stock_code_key],
        d.[canonical_description],
        d.[has_description_conflict],
        classification.[product_category],
        CASE
            WHEN classification.[product_category] = N'merchandise'
                THEN CONVERT(BIT, 1)
            WHEN classification.[product_category] IS NOT NULL
                THEN CONVERT(BIT, 0)
            ELSE NULL
        END,
        CASE
            WHEN classification.[product_category] IS NULL
                THEN N'unresolved'
            ELSE N'reviewed'
        END,
        CASE
            WHEN non_merch.[stock_code_key] IS NOT NULL
                THEN non_merch.[mapping_notes]
            WHEN explicit_unresolved.[stock_code_key] IS NOT NULL
                THEN explicit_unresolved.[mapping_notes]
            WHEN d.[canonical_basis] = 'potential_sale'
                THEN N'Reviewed merchandise with a valid potential-sale canonical description.'
            WHEN fallback_merch.[stock_code_key] IS NOT NULL
                THEN N'Approved fallback merchandise code.'
            WHEN d.[canonical_description] IS NULL
                THEN N'No valid canonical description or approved classification; unresolved.'
            ELSE N'No approved classification for this fallback description; unresolved.'
        END
    FROM [clean].[product_mapping] AS p
    INNER JOIN #ProductDescriptions AS d
        ON d.[stock_code_key] = p.[stock_code_key]
    LEFT JOIN #ApprovedNonMerchandise AS non_merch
        ON non_merch.[stock_code_key] = p.[stock_code_key]
    LEFT JOIN #ExplicitUnresolved AS explicit_unresolved
        ON explicit_unresolved.[stock_code_key] = p.[stock_code_key]
    LEFT JOIN #ApprovedFallbackMerchandise AS fallback_merch
        ON fallback_merch.[stock_code_key] = p.[stock_code_key]
    CROSS APPLY
    (
        VALUES
        (
            CASE
                WHEN non_merch.[stock_code_key] IS NOT NULL
                    THEN non_merch.[product_category]
                WHEN explicit_unresolved.[stock_code_key] IS NOT NULL
                    THEN NULL
                WHEN d.[canonical_basis] = 'potential_sale'
                    THEN N'merchandise'
                WHEN fallback_merch.[stock_code_key] IS NOT NULL
                    THEN N'merchandise'
                ELSE NULL
            END
        )
    ) AS classification([product_category]);

    SELECT
        @ProductMerchandiseCount = SUM
        (
            CASE WHEN [product_category] = N'merchandise'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductNonMerchandiseCount = SUM
        (
            CASE WHEN [product_category] IS NOT NULL
                       AND [product_category] <> N'merchandise'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductUnresolvedCount = SUM
        (
            CASE WHEN [mapping_status] = N'unresolved'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductReviewedCount = SUM
        (
            CASE WHEN [mapping_status] = N'reviewed'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductUnreviewedCount = SUM
        (
            CASE WHEN [mapping_status] = N'unreviewed'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ConsistentDescriptionCount = SUM
        (
            CASE WHEN [canonical_description] IS NOT NULL
                       AND [has_description_conflict] = 0
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @DescriptionConflictCount = SUM
        (
            CASE WHEN [has_description_conflict] = 1
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @MissingCanonicalDescriptionCount = SUM
        (
            CASE WHEN [canonical_description] IS NULL
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        )
    FROM #ProductDecisions;

    IF (SELECT COUNT_BIG(*) FROM #ProductDecisions) <> @ExpectedProductCodes
       OR @ProductMerchandiseCount <> @ExpectedMerchandiseCodes
       OR @ProductNonMerchandiseCount <> @ExpectedNonMerchandiseCodes
       OR @ProductUnresolvedCount <> @ExpectedUnresolvedCodes
       OR @ProductReviewedCount <> @ExpectedReviewedCodes
       OR @ProductUnreviewedCount <> 0
       OR @ConsistentDescriptionCount <> 3718
       OR @DescriptionConflictCount <> @ExpectedDescriptionConflicts
       OR @MissingCanonicalDescriptionCount <> @ExpectedMissingDescriptions
    BEGIN
        SELECT @ProductMerchandiseCount AS [actual_merchandise_codes],
               @ProductNonMerchandiseCount AS [actual_non_merchandise_codes],
               @ProductUnresolvedCount AS [actual_unresolved_codes],
               @ConsistentDescriptionCount AS [actual_consistent_descriptions],
               @DescriptionConflictCount AS [actual_description_conflicts],
               @MissingCanonicalDescriptionCount AS [actual_missing_descriptions];
        ;THROW 51410, N'Approved product classification or description-quality targets do not match.', 1;
    END;

    -- Every source-country value receives a controlled mapping. Ambiguous
    -- entities retain their source label rather than being expanded into an
    -- unsupported sovereign country.
    CREATE TABLE #CountryDecisions
    (
        [source_country_key] VARBINARY(100) NOT NULL PRIMARY KEY,
        [source_country] NVARCHAR(50) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [standard_country] NVARCHAR(100) NOT NULL,
        [standard_region] NVARCHAR(50) NOT NULL,
        [mapping_notes] NVARCHAR(500) NOT NULL
    );

    INSERT INTO #CountryDecisions
    (
        [source_country_key],
        [source_country],
        [standard_country],
        [standard_region],
        [mapping_notes]
    )
    SELECT
        CONVERT(VARBINARY(100), decisions.[source_country]),
        decisions.[source_country],
        decisions.[standard_country],
        decisions.[standard_region],
        decisions.[mapping_notes]
    FROM
    (
        VALUES
            (N'Australia', N'Australia', N'Oceania', N'Preserved source country name.'),
            (N'Austria', N'Austria', N'Europe', N'Preserved source country name.'),
            (N'Bahrain', N'Bahrain', N'Asia', N'Preserved source country name.'),
            (N'Belgium', N'Belgium', N'Europe', N'Preserved source country name.'),
            (N'Bermuda', N'Bermuda', N'North America', N'Preserved source territory name.'),
            (N'Brazil', N'Brazil', N'South America', N'Preserved source country name.'),
            (N'Canada', N'Canada', N'North America', N'Preserved source country name.'),
            (N'Channel Islands', N'Channel Islands', N'Europe', N'Preserved source entity; no sovereign-state expansion.'),
            (N'Cyprus', N'Cyprus', N'Europe', N'Preserved source country name.'),
            (N'Czech Republic', N'Czech Republic', N'Europe', N'Preserved source country name.'),
            (N'Denmark', N'Denmark', N'Europe', N'Preserved source country name.'),
            (N'EIRE', N'Ireland', N'Europe', N'Approved source alias for Ireland.'),
            (N'European Community', N'European Community', N'Europe', N'Preserved source entity; not converted to a country.'),
            (N'Finland', N'Finland', N'Europe', N'Preserved source country name.'),
            (N'France', N'France', N'Europe', N'Preserved source country name.'),
            (N'Germany', N'Germany', N'Europe', N'Preserved source country name.'),
            (N'Greece', N'Greece', N'Europe', N'Preserved source country name.'),
            (N'Hong Kong', N'Hong Kong', N'Asia', N'Preserved source entity; no sovereign-state expansion.'),
            (N'Iceland', N'Iceland', N'Europe', N'Preserved source country name.'),
            (N'Israel', N'Israel', N'Asia', N'Preserved source country name.'),
            (N'Italy', N'Italy', N'Europe', N'Preserved source country name.'),
            (N'Japan', N'Japan', N'Asia', N'Preserved source country name.'),
            (N'Korea', N'Korea', N'Asia', N'Preserved ambiguous source label; no country expansion.'),
            (N'Lebanon', N'Lebanon', N'Asia', N'Preserved source country name.'),
            (N'Lithuania', N'Lithuania', N'Europe', N'Preserved source country name.'),
            (N'Malta', N'Malta', N'Europe', N'Preserved source country name.'),
            (N'Netherlands', N'Netherlands', N'Europe', N'Preserved source country name.'),
            (N'Nigeria', N'Nigeria', N'Africa', N'Preserved source country name.'),
            (N'Norway', N'Norway', N'Europe', N'Preserved source country name.'),
            (N'Poland', N'Poland', N'Europe', N'Preserved source country name.'),
            (N'Portugal', N'Portugal', N'Europe', N'Preserved source country name.'),
            (N'RSA', N'South Africa', N'Africa', N'Approved source alias for South Africa.'),
            (N'Saudi Arabia', N'Saudi Arabia', N'Asia', N'Preserved source country name.'),
            (N'Singapore', N'Singapore', N'Asia', N'Preserved source country name.'),
            (N'Spain', N'Spain', N'Europe', N'Preserved source country name.'),
            (N'Sweden', N'Sweden', N'Europe', N'Preserved source country name.'),
            (N'Switzerland', N'Switzerland', N'Europe', N'Preserved source country name.'),
            (N'Thailand', N'Thailand', N'Asia', N'Preserved source country name.'),
            (N'USA', N'United States', N'North America', N'Approved source alias for the United States.'),
            (N'United Arab Emirates', N'United Arab Emirates', N'Asia', N'Preserved source country name.'),
            (N'United Kingdom', N'United Kingdom', N'Europe', N'Preserved source country name.'),
            (N'Unspecified', N'Unknown', N'Unknown', N'Explicit source placeholder; standardised as Unknown.'),
            (N'West Indies', N'West Indies', N'North America', N'Preserved ambiguous source region; no country expansion.')
    ) AS decisions
    (
        [source_country],
        [standard_country],
        [standard_region],
        [mapping_notes]
    );

    SELECT @CountryCoverageMismatchCount = COUNT_BIG(*)
    FROM [clean].[country_mapping] AS current_mapping
    FULL OUTER JOIN #CountryDecisions AS approved_mapping
        ON approved_mapping.[source_country_key]
            = current_mapping.[source_country_key]
    WHERE current_mapping.[source_country_key] IS NULL
       OR approved_mapping.[source_country_key] IS NULL;

    IF (SELECT COUNT_BIG(*) FROM #CountryDecisions) <> @ExpectedCountryValues
       OR @CountryCoverageMismatchCount <> 0
    BEGIN
        ;THROW 51411, N'The controlled country mapping does not cover exactly the 43 observed values.', 1;
    END;

    -- Apply mappings only when their substantive values differ. reviewed_at
    -- and processed_at are refreshed only on rows actually changed.
    UPDATE p
    SET
        [canonical_description] = d.[canonical_description],
        [has_description_conflict] = d.[has_description_conflict],
        [product_category] = d.[product_category],
        [is_merchandise] = d.[is_merchandise],
        [mapping_status] = d.[mapping_status],
        [mapping_version] = @ProductMappingVersion,
        [reviewed_at] = CASE
            WHEN d.[mapping_status] = N'reviewed' THEN @RunAt
            ELSE NULL
        END,
        [mapping_notes] = d.[mapping_notes]
    FROM [clean].[product_mapping] AS p
    INNER JOIN #ProductDecisions AS d
        ON d.[stock_code_key] = p.[stock_code_key]
    WHERE
        (p.[canonical_description] IS NULL
         AND d.[canonical_description] IS NOT NULL)
        OR (p.[canonical_description] IS NOT NULL
            AND d.[canonical_description] IS NULL)
        OR (p.[canonical_description] IS NOT NULL
            AND d.[canonical_description] IS NOT NULL
            AND CONVERT(VARBINARY(200), p.[canonical_description])
                <> CONVERT(VARBINARY(200), d.[canonical_description]))
        OR p.[has_description_conflict] IS NULL
        OR p.[has_description_conflict] <> d.[has_description_conflict]
        OR (p.[product_category] IS NULL AND d.[product_category] IS NOT NULL)
        OR (p.[product_category] IS NOT NULL AND d.[product_category] IS NULL)
        OR (p.[product_category] IS NOT NULL
            AND d.[product_category] IS NOT NULL
            AND CONVERT(VARBINARY(80), p.[product_category])
                <> CONVERT(VARBINARY(80), d.[product_category]))
        OR (p.[is_merchandise] IS NULL AND d.[is_merchandise] IS NOT NULL)
        OR (p.[is_merchandise] IS NOT NULL AND d.[is_merchandise] IS NULL)
        OR (p.[is_merchandise] IS NOT NULL
            AND d.[is_merchandise] IS NOT NULL
            AND p.[is_merchandise] <> d.[is_merchandise])
        OR CONVERT(VARBINARY(24), p.[mapping_status])
            <> CONVERT(VARBINARY(24), d.[mapping_status])
        OR CONVERT(VARBINARY(20), p.[mapping_version])
            <> CONVERT(VARBINARY(20), @ProductMappingVersion)
        OR (p.[mapping_notes] IS NULL AND d.[mapping_notes] IS NOT NULL)
        OR (p.[mapping_notes] IS NOT NULL AND d.[mapping_notes] IS NULL)
        OR (p.[mapping_notes] IS NOT NULL
            AND d.[mapping_notes] IS NOT NULL
            AND CONVERT(VARBINARY(1000), p.[mapping_notes])
                <> CONVERT(VARBINARY(1000), d.[mapping_notes]))
        OR (d.[mapping_status] = N'reviewed' AND p.[reviewed_at] IS NULL)
        OR (d.[mapping_status] = N'unresolved' AND p.[reviewed_at] IS NOT NULL);

    SET @ProductRowsUpdated = @@ROWCOUNT;

    UPDATE c
    SET
        [standard_country] = d.[standard_country],
        [standard_region] = d.[standard_region],
        [mapping_status] = N'reviewed',
        [mapping_version] = @CountryMappingVersion,
        [reviewed_at] = @RunAt,
        [mapping_notes] = d.[mapping_notes]
    FROM [clean].[country_mapping] AS c
    INNER JOIN #CountryDecisions AS d
        ON d.[source_country_key] = c.[source_country_key]
    WHERE (c.[standard_country] IS NULL)
        OR CONVERT(VARBINARY(200), c.[standard_country])
            <> CONVERT(VARBINARY(200), d.[standard_country])
        OR c.[standard_region] IS NULL
        OR CONVERT(VARBINARY(100), c.[standard_region])
            <> CONVERT(VARBINARY(100), d.[standard_region])
        OR CONVERT(VARBINARY(24), c.[mapping_status])
            <> CONVERT(VARBINARY(24), N'reviewed')
        OR CONVERT(VARBINARY(20), c.[mapping_version])
            <> CONVERT(VARBINARY(20), @CountryMappingVersion)
        OR c.[reviewed_at] IS NULL
        OR c.[mapping_notes] IS NULL
        OR CONVERT(VARBINARY(1000), c.[mapping_notes])
            <> CONVERT(VARBINARY(1000), d.[mapping_notes]);

    SET @CountryRowsUpdated = @@ROWCOUNT;

    UPDATE t
    SET
        [product_mapping_version] = @ProductMappingVersion,
        [country_mapping_version] = @CountryMappingVersion,
        [cleaning_rule_version] = @CleaningRuleVersion,
        [processed_at] = @RunAt
    FROM [clean].[retail_transactions] AS t
    WHERE CONVERT(VARBINARY(20), t.[product_mapping_version])
              <> CONVERT(VARBINARY(20), @ProductMappingVersion)
       OR CONVERT(VARBINARY(20), t.[country_mapping_version])
              <> CONVERT(VARBINARY(20), @CountryMappingVersion)
       OR CONVERT(VARBINARY(20), t.[cleaning_rule_version])
              <> CONVERT(VARBINARY(20), @CleaningRuleVersion);

    SET @TransactionRowsUpdated = @@ROWCOUNT;

    -- Validate post-update mapping state, preserved Task 3.3 flags, eligibility,
    -- and the complete analytical view before committing.
    SELECT
        @ProductMerchandiseCount = SUM
        (
            CASE WHEN [product_category] = N'merchandise'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductNonMerchandiseCount = SUM
        (
            CASE WHEN [product_category] IS NOT NULL
                       AND [product_category] <> N'merchandise'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductUnresolvedCount = SUM
        (
            CASE WHEN [mapping_status] = N'unresolved'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductReviewedCount = SUM
        (
            CASE WHEN [mapping_status] = N'reviewed'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ProductUnreviewedCount = SUM
        (
            CASE WHEN [mapping_status] = N'unreviewed'
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @ConsistentDescriptionCount = SUM
        (
            CASE WHEN [canonical_description] IS NOT NULL
                       AND [has_description_conflict] = 0
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @DescriptionConflictCount = SUM
        (
            CASE WHEN [has_description_conflict] = 1
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        ),
        @MissingCanonicalDescriptionCount = SUM
        (
            CASE WHEN [canonical_description] IS NULL
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        )
    FROM [clean].[product_mapping];

    SELECT @UnreviewedCountryCount = COUNT_BIG(*)
    FROM [clean].[country_mapping]
    WHERE [mapping_status] <> N'reviewed'
       OR [standard_country] IS NULL
       OR [standard_region] IS NULL
       OR CONVERT(VARBINARY(20), [mapping_version])
            <> CONVERT(VARBINARY(20), @CountryMappingVersion);

    SELECT
        @ViewRecordCount = COUNT_BIG(*),
        @VersionMismatchCount = SUM
        (
            CASE WHEN [mapping_versions_match] = 0
                 THEN CONVERT(BIGINT, 1) ELSE CONVERT(BIGINT, 0) END
        )
    FROM [clean].[vw_retail_transactions];

    SELECT @OutlierRecordCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE [quantity_outlier_flag] = 1
       OR [price_outlier_flag] = 1;

    SELECT @OutlierFlagStateMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions]
    WHERE
        (
            [transaction_category] = 'potential_sale'
            AND
            (
                [quantity_outlier_flag] IS NULL
                OR [price_outlier_flag] IS NULL
            )
        )
        OR
        (
            [transaction_category] <> 'potential_sale'
            AND
            (
                [quantity_outlier_flag] IS NOT NULL
                OR [price_outlier_flag] IS NOT NULL
            )
        );

    SELECT @ClassificationMismatchCount = COUNT_BIG(*)
    FROM [clean].[retail_transactions] AS c
    CROSS APPLY
    (
        VALUES
        (
            CASE
                WHEN c.[unit_price] < 0 THEN 'negative_price'
                WHEN c.[quantity] > 0 AND c.[unit_price] = 0
                    THEN 'zero_price_positive_quantity'
                WHEN c.[quantity] < 0 AND c.[unit_price] = 0
                    THEN 'zero_price_negative_quantity'
                WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
                 AND c.[quantity] > 0 AND c.[unit_price] > 0
                    THEN 'positive_quantity_cancellation'
                WHEN COALESCE(UNICODE(LEFT(c.[invoice], 1)), -1) <> 67
                 AND c.[quantity] < 0 AND c.[unit_price] > 0
                    THEN 'negative_quantity_non_cancellation'
                WHEN COALESCE(UNICODE(LEFT(c.[invoice], 1)), -1) <> 67
                 AND c.[quantity] > 0 AND c.[unit_price] > 0
                    THEN 'potential_sale'
                WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
                 AND c.[quantity] < 0 AND c.[unit_price] > 0
                    THEN 'potential_cancellation'
                ELSE 'other'
            END
        )
    ) AS [expected]([transaction_category])
    WHERE CONVERT(VARBINARY(40), c.[transaction_category])
        <> CONVERT(VARBINARY(40), [expected].[transaction_category]);

    SELECT
        @RetainedInvoiceCount = COUNT(DISTINCT [invoice_key]),
        @RetainedKnownCustomerCount = COUNT(DISTINCT [customer_id])
    FROM [clean].[retail_transactions];

    IF @ProductMerchandiseCount <> @ExpectedMerchandiseCodes
       OR @ProductNonMerchandiseCount <> @ExpectedNonMerchandiseCodes
       OR @ProductUnresolvedCount <> @ExpectedUnresolvedCodes
       OR @ProductReviewedCount <> @ExpectedReviewedCodes
       OR @ProductUnreviewedCount <> 0
       OR @ConsistentDescriptionCount <> 3718
       OR @DescriptionConflictCount <> @ExpectedDescriptionConflicts
       OR @MissingCanonicalDescriptionCount <> @ExpectedMissingDescriptions
       OR @UnreviewedCountryCount <> 0
       OR @ViewRecordCount <> @ExpectedCleanRecords
       OR @VersionMismatchCount <> 0
       OR @OutlierRecordCount <> @ExpectedOutlierRecords
       OR @OutlierFlagStateMismatchCount <> 0
       OR @ClassificationMismatchCount <> 0
       OR @PositiveEligibilityCount <> 0
       OR @RetainedInvoiceCount <> 53628
       OR @RetainedKnownCustomerCount <> 5942
    BEGIN
        ;THROW 51412, N'Post-update mapping, analytical-view, classification, IQR, or eligibility validation failed.', 1;
    END;

    -- Verify persisted decisions at exact-key level, not only aggregate counts.
    IF EXISTS
    (
        SELECT [stock_code_key], CONVERT(VARBINARY(200), [canonical_description]),
               [has_description_conflict], CONVERT(VARBINARY(80), [product_category]),
               [is_merchandise], CONVERT(VARBINARY(24), [mapping_status]),
               CONVERT(VARBINARY(1000), [mapping_notes])
        FROM #ProductDecisions
        EXCEPT
        SELECT [stock_code_key], CONVERT(VARBINARY(200), [canonical_description]),
               [has_description_conflict], CONVERT(VARBINARY(80), [product_category]),
               [is_merchandise], CONVERT(VARBINARY(24), [mapping_status]),
               CONVERT(VARBINARY(1000), [mapping_notes])
        FROM [clean].[product_mapping]
    ) OR EXISTS
    (
        SELECT [source_country_key], CONVERT(VARBINARY(200), [standard_country]),
               CONVERT(VARBINARY(100), [standard_region]),
               CONVERT(VARBINARY(1000), [mapping_notes])
        FROM #CountryDecisions
        EXCEPT
        SELECT [source_country_key], CONVERT(VARBINARY(200), [standard_country]),
               CONVERT(VARBINARY(100), [standard_region]),
               CONVERT(VARBINARY(1000), [mapping_notes])
        FROM [clean].[country_mapping]
    ) OR EXISTS
    (
        SELECT 1 FROM [clean].[product_mapping]
        WHERE CONVERT(VARBINARY(20), [mapping_version]) <> CONVERT(VARBINARY(20), @ProductMappingVersion)
           OR ([mapping_status] = N'reviewed' AND [reviewed_at] IS NULL)
           OR ([mapping_status] = N'unresolved' AND [reviewed_at] IS NOT NULL)
    ) OR EXISTS
    (
        SELECT 1 FROM [clean].[country_mapping] WHERE [reviewed_at] IS NULL
    ) OR EXISTS
    (
        SELECT 1 FROM [clean].[retail_transactions]
        WHERE CONVERT(VARBINARY(20), [cleaning_rule_version]) <> CONVERT(VARBINARY(20), @CleaningRuleVersion)
           OR [is_sales_eligible] = 1 OR [is_cancellation_eligible] = 1 OR [is_customer_kpi_eligible] = 1
    )
    BEGIN
        ;THROW 51414, N'Persisted mapping decisions, review timestamps, versions or eligibility do not match.', 1;
    END;

    -- Reconcile once more after version synchronisation; no financial or
    -- transaction-category values are updated by this task.
    SELECT
        @CleanRecordCount = COUNT_BIG(*),
        @CleanQuantity = SUM(CONVERT(BIGINT, [quantity])),
        @CleanAmount = SUM([signed_line_amount])
    FROM [clean].[retail_transactions];

    SET @RecordReconciliationDifference = @RawRecordCount - @CleanRecordCount - @ExcludedRecordCount;
    SET @QuantityReconciliationDifference = @RawQuantity - @CleanQuantity - @ExcludedQuantity;
    SET @FinancialReconciliationDifference = CONVERT(DECIMAL(28,4), @RawAmount)
        - CONVERT(DECIMAL(28,4), @CleanAmount) - CONVERT(DECIMAL(28,4), @ExcludedAmount);

    IF @CleanRecordCount <> @ExpectedCleanRecords
       OR @CleanQuantity <> @ExpectedCleanQuantity
       OR @CleanAmount <> @ExpectedCleanAmount
       OR @RecordReconciliationDifference <> 0
       OR @QuantityReconciliationDifference <> 0
       OR @FinancialReconciliationDifference <> 0
    BEGIN
        ;THROW 51413, N'Post-update clean-layer reconciliation failed.', 1;
    END;

    COMMIT TRANSACTION;

    -- Reproducible result sets: classification/description controls, country
    -- mappings, reconciliation controls, and rows changed in this execution.
    SELECT
        @ProductMappingCount AS [total_product_mappings],
        @ProductMerchandiseCount AS [merchandise_codes],
        @ProductNonMerchandiseCount AS [non_merchandise_codes],
        @ProductUnresolvedCount AS [unresolved_codes],
        @ProductReviewedCount AS [reviewed_mappings],
        @ProductUnreviewedCount AS [unreviewed_mappings],
        @ConsistentDescriptionCount AS [consistent_descriptions],
        @DescriptionConflictCount AS [description_conflicts],
        @MissingCanonicalDescriptionCount AS [missing_canonical_descriptions];

    SELECT
        c.[source_country],
        c.[standard_country],
        c.[standard_region],
        c.[mapping_status],
        c.[mapping_version],
        c.[mapping_notes],
        COUNT_BIG(t.[raw_transaction_id]) AS [retained_record_count],
        COALESCE(SUM(CONVERT(BIGINT, t.[quantity])), CONVERT(BIGINT, 0))
            AS [signed_quantity],
        COALESCE(SUM(t.[signed_line_amount]), CONVERT(DECIMAL(38,4), 0))
            AS [signed_amount]
    FROM [clean].[country_mapping] AS c
    LEFT JOIN [clean].[retail_transactions] AS t
        ON t.[source_country_key] = c.[source_country_key]
    GROUP BY
        c.[source_country_key],
        c.[source_country],
        c.[standard_country],
        c.[standard_region],
        c.[mapping_status],
        c.[mapping_version],
        c.[mapping_notes]
    ORDER BY c.[source_country_key];

    SELECT
        p.[product_category],
        p.[is_merchandise],
        p.[mapping_status],
        COUNT_BIG(*) AS [stock_code_count],
        SUM(COALESCE(a.[record_count], CONVERT(BIGINT, 0))) AS [retained_record_count],
        SUM(COALESCE(a.[signed_quantity], CONVERT(BIGINT, 0))) AS [signed_quantity],
        SUM(COALESCE(a.[signed_amount], CONVERT(DECIMAL(38,4), 0))) AS [signed_amount]
    FROM [clean].[product_mapping] AS p
    LEFT JOIN
    (
        SELECT [stock_code_key], COUNT_BIG(*) AS [record_count],
               SUM(CONVERT(BIGINT, [quantity])) AS [signed_quantity],
               SUM([signed_line_amount]) AS [signed_amount]
        FROM [clean].[retail_transactions]
        GROUP BY [stock_code_key]
    ) AS a ON a.[stock_code_key] = p.[stock_code_key]
    GROUP BY p.[product_category], p.[is_merchandise], p.[mapping_status]
    ORDER BY p.[mapping_status], p.[product_category];

    SELECT
        @RawRecordCount AS [raw_records],
        @CleanRecordCount AS [clean_records],
        @ExcludedRecordCount AS [excluded_records],
        @AuditRecordCount AS [audit_records],
        @CleanQuantity AS [clean_signed_quantity],
        @ExcludedQuantity AS [excluded_signed_quantity],
        @CleanAmount AS [clean_signed_amount],
        @ExcludedAmount AS [excluded_signed_amount],
        @RecordReconciliationDifference AS [record_reconciliation_difference],
        @QuantityReconciliationDifference AS [quantity_reconciliation_difference],
        @FinancialReconciliationDifference AS [financial_reconciliation_difference],
        @OutlierRecordCount AS [outlier_records],
        @RetainedInvoiceCount AS [retained_distinct_invoices],
        @RetainedKnownCustomerCount AS [retained_known_customers],
        @VersionMismatchCount AS [mapping_version_mismatches],
        @PositiveEligibilityCount AS [positive_eligibility_flags];

    SELECT
        @ProductRowsUpdated AS [product_mapping_rows_updated],
        @CountryRowsUpdated AS [country_mapping_rows_updated],
        @TransactionRowsUpdated AS [clean_transaction_rows_updated],
        @RunAt AS [run_timestamp_utc],
        @ProductMappingVersion AS [product_mapping_version],
        @CountryMappingVersion AS [country_mapping_version],
        @CleaningRuleVersion AS [cleaning_rule_version],
        @AuditRuleVersion AS [unchanged_audit_rule_version];
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0
        ROLLBACK TRANSACTION;

    THROW;
END CATCH;
GO
