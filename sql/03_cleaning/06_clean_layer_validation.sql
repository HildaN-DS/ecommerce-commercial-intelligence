-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 3.6: Complete independent clean-layer validation
-- Database: EcommerceAnalytics (SQL Server 2019+)
-- READ-ONLY against permanent tables. Uses session-local temporary tables.
-- Run the entire script in a dedicated session. Shared locks protect a consistent validation
-- window and may block concurrent writers. Counts refer to Scenario B
-- deduplication, not commercial eligibility exclusions.
-- ============================================================================
USE [EcommerceAnalytics];
GO

SET NOCOUNT ON;
IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR(N'Run validation in a session without an active transaction.', 16, 1);
    RETURN;
END;

SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET ANSI_PADDING ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET NUMERIC_ROUNDABORT OFF;

IF DB_NAME() <> N'EcommerceAnalytics'
    THROW 51600, N'Run clean-layer validation in EcommerceAnalytics.', 1;

IF OBJECT_ID(N'raw.retail_transactions', N'U') IS NULL
   OR OBJECT_ID(N'clean.retail_transactions', N'U') IS NULL
   OR OBJECT_ID(N'clean.transaction_audit', N'U') IS NULL
   OR OBJECT_ID(N'clean.product_mapping', N'U') IS NULL
   OR OBJECT_ID(N'clean.country_mapping', N'U') IS NULL
   OR OBJECT_ID(N'clean.vw_retail_transactions', N'V') IS NULL
    THROW 51601, N'Required raw or clean-layer tables are missing.', 1;

-- Declare report values once; derive actuals from the current database.
DECLARE @DuplicateRaw BIGINT, @DuplicateAudit BIGINT, @DuplicateClean BIGINT,
        @RawRecords BIGINT, @CleanRecords BIGINT, @ExcludedRecords BIGINT,
        @AuditRecords BIGINT, @RawQuantity BIGINT, @CleanQuantity BIGINT,
        @ExcludedQuantity BIGINT, @RawAmount DECIMAL(38,4),
        @CleanAmount DECIMAL(38,4), @ExcludedAmount DECIMAL(38,4),
        @MissingAudit BIGINT, @OrphanAudit BIGINT, @OrphanClean BIGINT,
        @RetainedWithoutClean BIGINT, @ExcludedWithClean BIGINT,
        @CleanWithoutRetained BIGINT, @DispositionMismatches BIGINT,
        @InvalidDispositions BIGINT, @InvalidReasons BIGINT,
        @AuditVersionMismatches BIGINT, @InvalidReferences BIGINT,
        @ReusedTargets BIGINT, @MatchedRaw BIGINT, @MissingRaw BIGINT,
        @InvoiceMismatch BIGINT, @StockMismatch BIGINT,
        @QuantityMismatch BIGINT, @PriceMismatch BIGINT,
        @DateMismatch BIGINT, @CustomerMismatch BIGINT,
        @CountryMismatch BIGINT, @AmountMismatch BIGINT,
        @AttributeMismatch BIGINT,
        @CategoryMismatches BIGINT,
        @DistinctInvoices BIGINT,
        @InvoiceCustomerConflicts BIGINT,
        @InvoiceCountryConflicts BIGINT,
        @MultipleDateInvoices BIGINT,
        @MultipleTimestampInvoices BIGINT,
        @SameDateMultipleTimestampInvoices BIGINT,
        @InvoiceKeyMismatches BIGINT,
        @CountryKeyMismatches BIGINT,
        @PotentialSaleRecords BIGINT,
        @QuantityOnlyOutliers BIGINT,
        @PriceOnlyOutliers BIGINT,
        @BothOutliers BIGINT,
        @OutlierFlagMismatches BIGINT,
        @FlagsOutsidePotentialSales BIGINT,
        @QuantityQ1 DECIMAL(18,8),
        @QuantityMedian DECIMAL(18,8),
        @QuantityQ3 DECIMAL(18,8),
        @QuantityIqr DECIMAL(18,8),
        @QuantityLowerBound DECIMAL(18,8),
        @QuantityUpperBound DECIMAL(18,8),
        @PriceQ1 DECIMAL(18,8),
        @PriceMedian DECIMAL(18,8),
        @PriceQ3 DECIMAL(18,8),
        @PriceIqr DECIMAL(18,8),
        @PriceLowerBound DECIMAL(18,8),
        @PriceUpperBound DECIMAL(18,8);


-- Additional report state is session-local; no persisted QA tables are created.
DECLARE @ProductCodes BIGINT, @ReviewedProducts BIGINT, @MerchandiseCodes BIGINT,
        @NonMerchandiseCodes BIGINT, @UnresolvedCodes BIGINT,
        @DescriptionConflicts BIGINT, @MissingDescriptions BIGINT,
        @ProductMismatch BIGINT, @CountryCodes BIGINT, @ReviewedCountries BIGINT,
        @CountryMappingMismatch BIGINT, @MissingProductLinks BIGINT, @MissingCountryLinks BIGINT,
        @MappingMismatch BIGINT, @RuleMismatch BIGINT, @StockKeyMismatch BIGINT,
        @FlagMismatch BIGINT, @FlagConflicts BIGINT, @CustomerViolations BIGINT,
        @EligibleSales BIGINT, @EligibleCancels BIGINT, @EligibleCustomers BIGINT,
        @Ineligible BIGINT, @Gross DECIMAL(38,4), @CancelValue DECIMAL(38,4),
        @Net DECIMAL(30,4), @ViewRows BIGINT, @ViewDistinct BIGINT,
        @ViewMissing BIGINT, @ViewUnexpected BIGINT, @ViewValueMismatch BIGINT,
        @ViewFlagMismatch BIGINT, @ViewTimestampMismatch BIGINT,
        @ViewPeriodMismatch BIGINT, @ViewPartialRows BIGINT, @ExpectedPartialRows BIGINT,
        @ViewLineageMismatch BIGINT, @ViewMappingMismatch BIGINT,
        @ViewAmount DECIMAL(38,4), @EligibilityGroupMismatch BIGINT;
DECLARE @ApprovedProductExceptions TABLE
(
    stock_key VARBINARY(40) PRIMARY KEY, category NVARCHAR(40) NULL,
    decision_type VARCHAR(12) NOT NULL
);
INSERT INTO @ApprovedProductExceptions VALUES
    (CONVERT(VARBINARY(40), N'DOT'), N'postage', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'POST'), N'postage', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'C2'), N'postage', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'23444'), N'postage', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'AMAZONFEE'), N'fee', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'BANK CHARGES'), N'fee', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'CRUK'), N'fee', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'23574'), N'fee', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'D'), N'discount', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'B'), N'bad_debt', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'S'), N'sample', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'22016'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_10'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_20'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_30'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_40'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_50'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_60'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_70'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_80'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'gift_0001_90'), N'voucher', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'ADJUST'), N'adjustment', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'ADJUST2'), N'adjustment', 'nonmerch'),
    (CONVERT(VARBINARY(40), N'M'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'm'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'TEST001'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'TEST002'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'15002'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'20852'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'21701'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'22126'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'23059'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'23595'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'35600A'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'35605A'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'35643'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'35956'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'35978'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'72038B'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'72732'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'72759'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'84641'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'DCGS0067'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'DCGS0073'), NULL, 'unresolved'),
    (CONVERT(VARBINARY(40), N'20779'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'21053'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'21254'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'21315'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'21346'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'21766'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'22003'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'23001'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'35001C'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'35631B'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'47567'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'49031B'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'79340P'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'79340W'), N'merchandise', 'fallback'),
    (CONVERT(VARBINARY(40), N'85219'), N'merchandise', 'fallback');
DECLARE @ApprovedCountries TABLE
(
    country_key VARBINARY(100) PRIMARY KEY, source_country NVARCHAR(50),
    standard_country NVARCHAR(100), standard_region NVARCHAR(50)
);
INSERT INTO @ApprovedCountries VALUES
    (CONVERT(VARBINARY(100), N'Australia'), N'Australia', N'Australia', N'Oceania'),
    (CONVERT(VARBINARY(100), N'Austria'), N'Austria', N'Austria', N'Europe'),
    (CONVERT(VARBINARY(100), N'Bahrain'), N'Bahrain', N'Bahrain', N'Asia'),
    (CONVERT(VARBINARY(100), N'Belgium'), N'Belgium', N'Belgium', N'Europe'),
    (CONVERT(VARBINARY(100), N'Bermuda'), N'Bermuda', N'Bermuda', N'North America'),
    (CONVERT(VARBINARY(100), N'Brazil'), N'Brazil', N'Brazil', N'South America'),
    (CONVERT(VARBINARY(100), N'Canada'), N'Canada', N'Canada', N'North America'),
    (CONVERT(VARBINARY(100), N'Channel Islands'), N'Channel Islands', N'Channel Islands', N'Europe'),
    (CONVERT(VARBINARY(100), N'Cyprus'), N'Cyprus', N'Cyprus', N'Europe'),
    (CONVERT(VARBINARY(100), N'Czech Republic'), N'Czech Republic', N'Czech Republic', N'Europe'),
    (CONVERT(VARBINARY(100), N'Denmark'), N'Denmark', N'Denmark', N'Europe'),
    (CONVERT(VARBINARY(100), N'EIRE'), N'EIRE', N'Ireland', N'Europe'),
    (CONVERT(VARBINARY(100), N'European Community'), N'European Community', N'European Community', N'Europe'),
    (CONVERT(VARBINARY(100), N'Finland'), N'Finland', N'Finland', N'Europe'),
    (CONVERT(VARBINARY(100), N'France'), N'France', N'France', N'Europe'),
    (CONVERT(VARBINARY(100), N'Germany'), N'Germany', N'Germany', N'Europe'),
    (CONVERT(VARBINARY(100), N'Greece'), N'Greece', N'Greece', N'Europe'),
    (CONVERT(VARBINARY(100), N'Hong Kong'), N'Hong Kong', N'Hong Kong', N'Asia'),
    (CONVERT(VARBINARY(100), N'Iceland'), N'Iceland', N'Iceland', N'Europe'),
    (CONVERT(VARBINARY(100), N'Israel'), N'Israel', N'Israel', N'Asia'),
    (CONVERT(VARBINARY(100), N'Italy'), N'Italy', N'Italy', N'Europe'),
    (CONVERT(VARBINARY(100), N'Japan'), N'Japan', N'Japan', N'Asia'),
    (CONVERT(VARBINARY(100), N'Korea'), N'Korea', N'Korea', N'Asia'),
    (CONVERT(VARBINARY(100), N'Lebanon'), N'Lebanon', N'Lebanon', N'Asia'),
    (CONVERT(VARBINARY(100), N'Lithuania'), N'Lithuania', N'Lithuania', N'Europe'),
    (CONVERT(VARBINARY(100), N'Malta'), N'Malta', N'Malta', N'Europe'),
    (CONVERT(VARBINARY(100), N'Netherlands'), N'Netherlands', N'Netherlands', N'Europe'),
    (CONVERT(VARBINARY(100), N'Nigeria'), N'Nigeria', N'Nigeria', N'Africa'),
    (CONVERT(VARBINARY(100), N'Norway'), N'Norway', N'Norway', N'Europe'),
    (CONVERT(VARBINARY(100), N'Poland'), N'Poland', N'Poland', N'Europe'),
    (CONVERT(VARBINARY(100), N'Portugal'), N'Portugal', N'Portugal', N'Europe'),
    (CONVERT(VARBINARY(100), N'RSA'), N'RSA', N'South Africa', N'Africa'),
    (CONVERT(VARBINARY(100), N'Saudi Arabia'), N'Saudi Arabia', N'Saudi Arabia', N'Asia'),
    (CONVERT(VARBINARY(100), N'Singapore'), N'Singapore', N'Singapore', N'Asia'),
    (CONVERT(VARBINARY(100), N'Spain'), N'Spain', N'Spain', N'Europe'),
    (CONVERT(VARBINARY(100), N'Sweden'), N'Sweden', N'Sweden', N'Europe'),
    (CONVERT(VARBINARY(100), N'Switzerland'), N'Switzerland', N'Switzerland', N'Europe'),
    (CONVERT(VARBINARY(100), N'Thailand'), N'Thailand', N'Thailand', N'Asia'),
    (CONVERT(VARBINARY(100), N'USA'), N'USA', N'United States', N'North America'),
    (CONVERT(VARBINARY(100), N'United Arab Emirates'), N'United Arab Emirates', N'United Arab Emirates', N'Asia'),
    (CONVERT(VARBINARY(100), N'United Kingdom'), N'United Kingdom', N'United Kingdom', N'Europe'),
    (CONVERT(VARBINARY(100), N'Unspecified'), N'Unspecified', N'Unknown', N'Unknown'),
    (CONVERT(VARBINARY(100), N'West Indies'), N'West Indies', N'West Indies', N'North America');
DECLARE @ActualEligibility TABLE
(
    sales BIT, cancellation BIT, customer_kpi BIT, records BIGINT,
    invoices BIGINT, known_customers BIGINT, quantity BIGINT, amount DECIMAL(38,4),
    PRIMARY KEY(sales, cancellation, customer_kpi)
);
DECLARE @ExpectedEligibility TABLE
(
    sales BIT, cancellation BIT, customer_kpi BIT, records BIGINT,
    invoices BIGINT, known_customers BIGINT, quantity BIGINT, amount DECIMAL(38,4),
    PRIMARY KEY(sales, cancellation, customer_kpi)
);
INSERT INTO @ExpectedEligibility VALUES
    (1,0,1,788113,36594,5852,10532207,17123635.9970),
    (1,0,0,226881,2922,0,689656,2575930.1300),
    (0,1,0,17970,7404,2445,-469867,-719642.6600),
    (0,0,0,11884,10839,1206,-310152,-70161.3490);
DECLARE @QA TABLE (result_set INT NOT NULL, stage VARCHAR(10) NOT NULL, control_name NVARCHAR(100) PRIMARY KEY, status VARCHAR(4) NOT NULL);

DROP TABLE IF EXISTS #TransactionIntegrity;
DROP TABLE IF EXISTS #ExpectedProducts;
DROP TABLE IF EXISTS #ExpectedFlags;
DROP TABLE IF EXISTS #InvoiceTimes;

BEGIN TRY
    BEGIN TRANSACTION;

    -- Check identities independently before joining, so duplicated keys cannot
    -- inflate financial totals or conceal lineage errors. Count duplicate groups.
    SELECT @DuplicateRaw = COUNT_BIG(*)
    FROM (
        SELECT [raw_transaction_id]
        FROM [raw].[retail_transactions] WITH (TABLOCK, HOLDLOCK)
        GROUP BY [raw_transaction_id] HAVING COUNT_BIG(*) > 1
    ) AS d;

    SELECT @DuplicateAudit = COUNT_BIG(*)
    FROM (
        SELECT [raw_transaction_id]
        FROM [clean].[transaction_audit] WITH (TABLOCK, HOLDLOCK)
        GROUP BY [raw_transaction_id] HAVING COUNT_BIG(*) > 1
    ) AS d;

    SELECT @DuplicateClean = COUNT_BIG(*)
    FROM (
        SELECT [raw_transaction_id]
        FROM [clean].[retail_transactions] WITH (TABLOCK, HOLDLOCK)
        GROUP BY [raw_transaction_id] HAVING COUNT_BIG(*) > 1
    ) AS d;

    IF @DuplicateRaw <> 0 OR @DuplicateAudit <> 0 OR @DuplicateClean <> 0
    BEGIN
        SELECT @DuplicateRaw AS [duplicate_raw_identities],
               @DuplicateAudit AS [duplicate_audit_identities],
               @DuplicateClean AS [duplicate_clean_identities],
               N'FAIL' AS [lineage_check];
        THROW 51602, N'Duplicate identities prevent reliable reconciliation.', 1;
    END;

    -- One full identity join and aggregation supplies all three reports.
    -- With verified unique identities, each raw/audit/clean row occurs once.
    -- Non-null source attributes follow the deployed schema; customer_id is
    -- nullable and must be compared explicitly. Binary text plus byte length
    -- preserves case, spaces and exact source representation.
    ;WITH lineage AS
    (
        SELECT
            r.[raw_transaction_id] AS raw_id,
            a.[raw_transaction_id] AS audit_id,
            c.[raw_transaction_id] AS clean_id,
            CONVERT(VARBINARY(8), a.[disposition]) AS disposition_key,
            CONVERT(VARBINARY(40), a.[reason_code]) AS reason_key,
            CONVERT(VARBINARY(20), a.[cleaning_rule_version]) AS audit_version_key,
            r.[quantity] AS raw_quantity, c.[quantity] AS clean_quantity,
            CONVERT(DECIMAL(19,0), r.[quantity]) * r.[unit_price] AS raw_amount,
            c.[signed_line_amount] AS clean_amount,
            CASE WHEN r.[raw_transaction_id] IS NOT NULL AND c.[raw_transaction_id] IS NOT NULL THEN 1 ELSE 0 END AS is_matched,
            CASE WHEN CONVERT(VARBINARY(40), c.[invoice]) <> CONVERT(VARBINARY(40), r.[invoice])
                       OR DATALENGTH(c.[invoice]) <> DATALENGTH(r.[invoice]) THEN 1 ELSE 0 END AS invoice_diff,
            CASE WHEN CONVERT(VARBINARY(40), c.[stock_code]) <> CONVERT(VARBINARY(40), r.[stock_code])
                       OR DATALENGTH(c.[stock_code]) <> DATALENGTH(r.[stock_code]) THEN 1 ELSE 0 END AS stock_diff,
            CASE WHEN c.[quantity] <> r.[quantity] THEN 1 ELSE 0 END AS quantity_diff,
            CASE WHEN c.[unit_price] <> r.[unit_price] THEN 1 ELSE 0 END AS price_diff,
            CASE WHEN c.[invoice_date] <> r.[invoice_date] THEN 1 ELSE 0 END AS date_diff,
            CASE WHEN c.[customer_id] <> r.[customer_id]
                       OR (c.[customer_id] IS NULL AND r.[customer_id] IS NOT NULL)
                       OR (c.[customer_id] IS NOT NULL AND r.[customer_id] IS NULL)
                 THEN 1 ELSE 0 END AS customer_diff,
            CASE WHEN CONVERT(VARBINARY(100), c.[source_country]) <> CONVERT(VARBINARY(100), r.[country])
                       OR DATALENGTH(c.[source_country]) <> DATALENGTH(r.[country]) THEN 1 ELSE 0 END AS country_diff,
            CASE WHEN c.[signed_line_amount] <> CONVERT(DECIMAL(19,0), r.[quantity]) * r.[unit_price]
                 THEN 1 ELSE 0 END AS amount_diff
        FROM [raw].[retail_transactions] AS r WITH (TABLOCK, HOLDLOCK)
        FULL OUTER JOIN [clean].[transaction_audit] AS a WITH (TABLOCK, HOLDLOCK)
            ON a.[raw_transaction_id] = r.[raw_transaction_id]
        FULL OUTER JOIN [clean].[retail_transactions] AS c WITH (TABLOCK, HOLDLOCK)
            ON c.[raw_transaction_id] = COALESCE(r.[raw_transaction_id], a.[raw_transaction_id])
    ),
    assessed AS
    (
        SELECT l.*,
            CASE WHEN disposition_key = CONVERT(VARBINARY(8), 'retained') THEN 1
                 WHEN disposition_key = CONVERT(VARBINARY(8), 'excluded') THEN 2
                 ELSE 0 END AS disposition_type
        FROM lineage AS l
    )
    SELECT
        @RawRecords = COUNT_BIG(raw_id),
        @CleanRecords = COUNT_BIG(clean_id),
        @AuditRecords = COUNT_BIG(audit_id),
        @ExcludedRecords = COUNT_BIG(CASE WHEN raw_id IS NOT NULL AND disposition_type = 2 THEN 1 END),
        @RawQuantity = COALESCE(SUM(CONVERT(BIGINT, raw_quantity)), 0),
        @CleanQuantity = COALESCE(SUM(CONVERT(BIGINT, clean_quantity)), 0),
        @ExcludedQuantity = COALESCE(SUM(CASE WHEN disposition_type = 2 THEN CONVERT(BIGINT, raw_quantity) END), 0),
        @RawAmount = COALESCE(SUM(raw_amount), 0),
        @CleanAmount = COALESCE(SUM(clean_amount), 0),
        @ExcludedAmount = COALESCE(SUM(CASE WHEN disposition_type = 2 THEN raw_amount END), 0),
        @MissingAudit = COUNT_BIG(CASE WHEN raw_id IS NOT NULL AND audit_id IS NULL THEN 1 END),
        @OrphanAudit = COUNT_BIG(CASE WHEN raw_id IS NULL AND audit_id IS NOT NULL THEN 1 END),
        @OrphanClean = COUNT_BIG(CASE WHEN raw_id IS NULL AND clean_id IS NOT NULL THEN 1 END),
        @RetainedWithoutClean = COUNT_BIG(CASE WHEN disposition_type = 1 AND clean_id IS NULL THEN 1 END),
        @ExcludedWithClean = COUNT_BIG(CASE WHEN disposition_type = 2 AND clean_id IS NOT NULL THEN 1 END),
        @CleanWithoutRetained = COUNT_BIG(CASE WHEN clean_id IS NOT NULL AND disposition_type <> 1 THEN 1 END),
        @InvalidDispositions = COUNT_BIG(CASE WHEN audit_id IS NOT NULL AND disposition_type = 0 THEN 1 END),
        @DispositionMismatches = COUNT_BIG(CASE
            WHEN (audit_id IS NOT NULL AND disposition_type = 0)
              OR (disposition_type = 1 AND clean_id IS NULL)
              OR (clean_id IS NOT NULL AND disposition_type <> 1) THEN 1 END),
        @InvalidReasons = COUNT_BIG(CASE WHEN audit_id IS NOT NULL AND
            (reason_key IS NULL OR
             (disposition_type = 1 AND reason_key NOT IN
                (CONVERT(VARBINARY(40), 'retained_unique'),
                 CONVERT(VARBINARY(40), 'retained_within_sheet_multiplicity'),
                 CONVERT(VARBINARY(40), 'retained_cross_sheet_preferred')))
             OR (disposition_type = 2 AND reason_key <> CONVERT(VARBINARY(40), 'excluded_cross_sheet_duplicate')))
            THEN 1 END),
        @AuditVersionMismatches = COUNT_BIG(CASE WHEN audit_id IS NOT NULL
            AND (audit_version_key IS NULL OR audit_version_key <> CONVERT(VARBINARY(20), 'P3.2-ScenarioB-v1')) THEN 1 END),
        @MatchedRaw = COUNT_BIG(CASE WHEN is_matched = 1 THEN 1 END),
        @MissingRaw = COUNT_BIG(CASE WHEN clean_id IS NOT NULL AND raw_id IS NULL THEN 1 END),
        @InvoiceMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND invoice_diff = 1 THEN 1 END),
        @StockMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND stock_diff = 1 THEN 1 END),
        @QuantityMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND quantity_diff = 1 THEN 1 END),
        @PriceMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND price_diff = 1 THEN 1 END),
        @DateMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND date_diff = 1 THEN 1 END),
        @CustomerMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND customer_diff = 1 THEN 1 END),
        @CountryMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND country_diff = 1 THEN 1 END),
        @AmountMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND amount_diff = 1 THEN 1 END),
        @AttributeMismatch = COUNT_BIG(CASE WHEN is_matched = 1 AND
            (invoice_diff + stock_diff + quantity_diff + price_diff + date_diff
             + customer_diff + country_diff + amount_diff) > 0 THEN 1 END)
    FROM assessed;

    -- Every exclusion must link to a retained exact-match row from the other
    -- worksheet of the same source workbook. EXCEPT compares nullable
    -- description/customer fields without sentinel values.
    SELECT @InvalidReferences = COUNT_BIG(*)
    FROM [clean].[transaction_audit] AS a
    LEFT JOIN [raw].[retail_transactions] AS e
        ON e.[raw_transaction_id] = a.[raw_transaction_id]
    LEFT JOIN [clean].[transaction_audit] AS k
        ON k.[raw_transaction_id] = a.[deduplicated_to_raw_transaction_id]
    LEFT JOIN [clean].[retail_transactions] AS c
        ON c.[raw_transaction_id] = a.[deduplicated_to_raw_transaction_id]
    LEFT JOIN [raw].[retail_transactions] AS r
        ON r.[raw_transaction_id] = a.[deduplicated_to_raw_transaction_id]
    WHERE
        (CONVERT(VARBINARY(8), a.[disposition]) = CONVERT(VARBINARY(8), 'excluded')
         AND (
             a.[deduplicated_to_raw_transaction_id] IS NULL
             OR a.[deduplicated_to_raw_transaction_id] = a.[raw_transaction_id]
             OR e.[raw_transaction_id] IS NULL
             OR k.[raw_transaction_id] IS NULL
             OR CONVERT(VARBINARY(8), k.[disposition]) <> CONVERT(VARBINARY(8), 'retained')
             OR c.[raw_transaction_id] IS NULL OR r.[raw_transaction_id] IS NULL
             OR CONVERT(VARBINARY(510), e.[source_file]) <> CONVERT(VARBINARY(510), r.[source_file])
             OR DATALENGTH(e.[source_file]) <> DATALENGTH(r.[source_file])
             OR (CONVERT(VARBINARY(256), e.[source_sheet]) = CONVERT(VARBINARY(256), r.[source_sheet])
                 AND DATALENGTH(e.[source_sheet]) = DATALENGTH(r.[source_sheet]))
             OR EXISTS (
                 SELECT CONVERT(VARBINARY(40), e.[invoice]), DATALENGTH(e.[invoice]),
                        CONVERT(VARBINARY(40), e.[stock_code]), DATALENGTH(e.[stock_code]),
                        CONVERT(VARBINARY(200), e.[description]), DATALENGTH(e.[description]),
                        e.[quantity], e.[unit_price], e.[invoice_date], e.[customer_id],
                        CONVERT(VARBINARY(100), e.[country]), DATALENGTH(e.[country])
                 EXCEPT
                 SELECT CONVERT(VARBINARY(40), r.[invoice]), DATALENGTH(r.[invoice]),
                        CONVERT(VARBINARY(40), r.[stock_code]), DATALENGTH(r.[stock_code]),
                        CONVERT(VARBINARY(200), r.[description]), DATALENGTH(r.[description]),
                        r.[quantity], r.[unit_price], r.[invoice_date], r.[customer_id],
                        CONVERT(VARBINARY(100), r.[country]), DATALENGTH(r.[country])
             )
         ))
        OR ((a.[disposition] IS NULL OR CONVERT(VARBINARY(8), a.[disposition]) <> CONVERT(VARBINARY(8), 'excluded'))
            AND a.[deduplicated_to_raw_transaction_id] IS NOT NULL);

    -- Scenario B pairs occurrences one-to-one for this two-sheet dataset.
    SELECT @ReusedTargets = COUNT_BIG(*)
    FROM (
        SELECT [deduplicated_to_raw_transaction_id]
        FROM [clean].[transaction_audit]
        WHERE [deduplicated_to_raw_transaction_id] IS NOT NULL
        GROUP BY [deduplicated_to_raw_transaction_id]
        HAVING COUNT_BIG(*) > 1
    ) AS d;

    -- Derive the category once from source attributes, never from the stored
    -- category. Keep only the fields needed for the new integrity reports.
    SELECT
        c.[raw_transaction_id],
        CONVERT(VARBINARY(40), c.[stock_code]) AS [stock_key],
        expected.[category] AS [expected_category],
        CONVERT(VARBINARY(40), c.[invoice]) AS [invoice_key],
        DATALENGTH(c.[invoice]) AS [invoice_bytes],
        CONVERT(VARBINARY(100), c.[source_country]) AS [country_key],
        DATALENGTH(c.[source_country]) AS [country_bytes],
        c.[customer_id], c.[invoice_date], c.[quantity], c.[unit_price],
        c.[quantity_outlier_flag], c.[price_outlier_flag],
        CONVERT(BIT, CASE WHEN expected.[category] = 'potential_sale'
                         THEN 1 ELSE 0 END) AS [is_potential_sale],
        CONVERT(BIT, CASE WHEN
            CONVERT(VARBINARY(40), c.[transaction_category])
                <> CONVERT(VARBINARY(40), expected.[category])
            OR DATALENGTH(c.[transaction_category]) <> DATALENGTH(expected.[category])
            THEN 1 ELSE 0 END) AS [category_mismatch],
        CONVERT(BIT, CASE WHEN c.[invoice_key] <> CONVERT(VARBINARY(40), c.[invoice])
            OR DATALENGTH(c.[invoice_key]) <> DATALENGTH(c.[invoice])
            THEN 1 ELSE 0 END) AS [invoice_key_mismatch],
        CONVERT(BIT, CASE WHEN c.[source_country_key] <> CONVERT(VARBINARY(100), c.[source_country])
            OR DATALENGTH(c.[source_country_key]) <> DATALENGTH(c.[source_country])
            THEN 1 ELSE 0 END) AS [country_key_mismatch]
    INTO #TransactionIntegrity
    FROM [clean].[retail_transactions] AS c WITH (TABLOCK, HOLDLOCK)
    CROSS APPLY (VALUES (CASE
        WHEN c.[unit_price] < 0 THEN 'negative_price'
        WHEN c.[quantity] > 0 AND c.[unit_price] = 0 THEN 'zero_price_positive_quantity'
        WHEN c.[quantity] < 0 AND c.[unit_price] = 0 THEN 'zero_price_negative_quantity'
        WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
             AND c.[quantity] > 0 AND c.[unit_price] > 0 THEN 'positive_quantity_cancellation'
        WHEN COALESCE(UNICODE(LEFT(c.[invoice], 1)), -1) <> 67
             AND c.[quantity] < 0 AND c.[unit_price] > 0 THEN 'negative_quantity_non_cancellation'
        WHEN COALESCE(UNICODE(LEFT(c.[invoice], 1)), -1) <> 67
             AND c.[quantity] > 0 AND c.[unit_price] > 0 THEN 'potential_sale'
        WHEN UNICODE(LEFT(c.[invoice], 1)) = 67
             AND c.[quantity] < 0 AND c.[unit_price] > 0 THEN 'potential_cancellation'
        ELSE 'other'
    END)) AS expected([category]);

    CREATE UNIQUE CLUSTERED INDEX IX_TransactionIntegrity_id ON #TransactionIntegrity(raw_transaction_id);

    -- Group by independently derived invoice identity. MIN/MAX is sufficient
    -- to detect multiple known customers, dates and timestamps; count known
    -- customers separately to detect mixed known/unknown identities.
    ;WITH invoice_stats AS
    (
        SELECT [invoice_key], [invoice_bytes],
            COUNT_BIG(*) AS [record_count],
            COUNT_BIG([customer_id]) AS [known_customer_records],
            MIN([customer_id]) AS [min_customer], MAX([customer_id]) AS [max_customer],
            COUNT_BIG(DISTINCT [country_key]) AS [country_count],
            MIN([country_bytes]) AS [min_country_bytes], MAX([country_bytes]) AS [max_country_bytes],
            MIN([invoice_date]) AS [first_timestamp], MAX([invoice_date]) AS [last_timestamp],
            COUNT_BIG(CASE WHEN [is_potential_sale] = 1 THEN 1 END) AS [potential_sales],
            COUNT_BIG(CASE WHEN [category_mismatch] = 1 THEN 1 END) AS [category_mismatches],
            COUNT_BIG(CASE WHEN [invoice_key_mismatch] = 1 THEN 1 END) AS [invoice_key_mismatches],
            COUNT_BIG(CASE WHEN [country_key_mismatch] = 1 THEN 1 END) AS [country_key_mismatches]
        FROM #TransactionIntegrity
        GROUP BY [invoice_key], [invoice_bytes]
    )
    SELECT
        @DistinctInvoices = COUNT_BIG(*),
        @CategoryMismatches = COALESCE(SUM([category_mismatches]), 0),
        @PotentialSaleRecords = COALESCE(SUM([potential_sales]), 0),
        @InvoiceKeyMismatches = COALESCE(SUM([invoice_key_mismatches]), 0),
        @CountryKeyMismatches = COALESCE(SUM([country_key_mismatches]), 0),
        @InvoiceCustomerConflicts = COUNT_BIG(CASE WHEN [min_customer] <> [max_customer]
            OR ([known_customer_records] > 0 AND [known_customer_records] < [record_count]) THEN 1 END),
        @InvoiceCountryConflicts = COUNT_BIG(CASE WHEN [country_count] > 1
            OR [min_country_bytes] <> [max_country_bytes] THEN 1 END),
        @MultipleDateInvoices = COUNT_BIG(CASE WHEN CONVERT(DATE, [first_timestamp])
            <> CONVERT(DATE, [last_timestamp]) THEN 1 END),
        @MultipleTimestampInvoices = COUNT_BIG(CASE WHEN [first_timestamp] <> [last_timestamp] THEN 1 END),
        @SameDateMultipleTimestampInvoices = COUNT_BIG(CASE WHEN [first_timestamp] <> [last_timestamp]
            AND CONVERT(DATE, [first_timestamp]) = CONVERT(DATE, [last_timestamp]) THEN 1 END)
    FROM invoice_stats;

    IF @PotentialSaleRecords = 0
        THROW 51603, N'No independently derived potential-sale records are available for IQR validation.', 1;

    -- Recompute continuous quartiles from the independent potential-sale
    -- population, using the same eight-decimal precision as Task 3.3.
    ;WITH percentile_values AS
    (
        SELECT
            CONVERT(DECIMAL(18,8), PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY [quantity]) OVER ()) AS [quantity_q1],
            CONVERT(DECIMAL(18,8), PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY [quantity]) OVER ()) AS [quantity_median],
            CONVERT(DECIMAL(18,8), PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY [quantity]) OVER ()) AS [quantity_q3],
            CONVERT(DECIMAL(18,8), PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY [unit_price]) OVER ()) AS [price_q1],
            CONVERT(DECIMAL(18,8), PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY [unit_price]) OVER ()) AS [price_median],
            CONVERT(DECIMAL(18,8), PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY [unit_price]) OVER ()) AS [price_q3]
        FROM #TransactionIntegrity
        WHERE [is_potential_sale] = 1
    )
    SELECT @QuantityQ1 = MIN([quantity_q1]), @QuantityMedian = MIN([quantity_median]),
           @QuantityQ3 = MIN([quantity_q3]), @PriceQ1 = MIN([price_q1]),
           @PriceMedian = MIN([price_median]), @PriceQ3 = MIN([price_q3])
    FROM percentile_values;

    SET @QuantityIqr = @QuantityQ3 - @QuantityQ1;
    SET @QuantityLowerBound = @QuantityQ1 - CONVERT(DECIMAL(2,1), 1.5) * @QuantityIqr;
    SET @QuantityUpperBound = @QuantityQ3 + CONVERT(DECIMAL(2,1), 1.5) * @QuantityIqr;
    SET @PriceIqr = @PriceQ3 - @PriceQ1;
    SET @PriceLowerBound = @PriceQ1 - CONVERT(DECIMAL(2,1), 1.5) * @PriceIqr;
    SET @PriceUpperBound = @PriceQ3 + CONVERT(DECIMAL(2,1), 1.5) * @PriceIqr;

    -- Strictly outside the bounds = outlier; equality is not an outlier.
    -- Non-potential-sale records must retain NULL flags.
    ;WITH flag_assessment AS
    (
        SELECT [is_potential_sale], [quantity_outlier_flag], [price_outlier_flag],
            CASE WHEN [is_potential_sale] = 0 THEN NULL
                 WHEN [quantity] < @QuantityLowerBound OR [quantity] > @QuantityUpperBound
                 THEN 1 ELSE 0 END AS [expected_quantity_flag],
            CASE WHEN [is_potential_sale] = 0 THEN NULL
                 WHEN [unit_price] < @PriceLowerBound OR [unit_price] > @PriceUpperBound
                 THEN 1 ELSE 0 END AS [expected_price_flag]
        FROM #TransactionIntegrity
    )
    SELECT
        @QuantityOnlyOutliers = COUNT_BIG(CASE WHEN [expected_quantity_flag] = 1
            AND [expected_price_flag] = 0 THEN 1 END),
        @PriceOnlyOutliers = COUNT_BIG(CASE WHEN [expected_quantity_flag] = 0
            AND [expected_price_flag] = 1 THEN 1 END),
        @BothOutliers = COUNT_BIG(CASE WHEN [expected_quantity_flag] = 1
            AND [expected_price_flag] = 1 THEN 1 END),
        @OutlierFlagMismatches = COUNT_BIG(CASE WHEN [is_potential_sale] = 1 AND
            ([quantity_outlier_flag] IS NULL OR [price_outlier_flag] IS NULL
             OR [quantity_outlier_flag] <> [expected_quantity_flag]
             OR [price_outlier_flag] <> [expected_price_flag]) THEN 1 END),
        @FlagsOutsidePotentialSales = COUNT_BIG(CASE WHEN [is_potential_sale] = 0
            AND ([quantity_outlier_flag] IS NOT NULL OR [price_outlier_flag] IS NOT NULL) THEN 1 END)
    FROM flag_assessment;

    -- Stage 3.6.3: Rebuild canonical descriptions and approved classifications
    -- from retained source rows, not the stored mapping decisions.
    ;WITH description_counts AS
    (
        SELECT t.stock_key, CONVERT(VARBINARY(200),r.[description]) AS description_key,
               MIN(r.[description] COLLATE Latin1_General_100_BIN2) AS description,
               COUNT_BIG(CASE WHEN t.is_potential_sale = 1 THEN 1 END) AS sale_frequency,
               COUNT_BIG(*) AS retained_frequency
        FROM #TransactionIntegrity AS t
        JOIN [raw].[retail_transactions] AS r ON r.raw_transaction_id = t.raw_transaction_id
        WHERE NULLIF(LTRIM(RTRIM(REPLACE(REPLACE(REPLACE(r.[description],NCHAR(9),N' '),NCHAR(10),N' '),NCHAR(13),N' '))),N'') IS NOT NULL
        GROUP BY t.stock_key, CONVERT(VARBINARY(200),r.[description])
    ), ranked AS
    (
        SELECT *, COUNT_BIG(*) OVER(PARTITION BY stock_key) AS description_count,
               ROW_NUMBER() OVER(PARTITION BY stock_key ORDER BY
                    CASE WHEN sale_frequency > 0 THEN 1 ELSE 0 END DESC,
                    CASE WHEN sale_frequency > 0 THEN sale_frequency ELSE retained_frequency END DESC,
                    description_key) AS rn
        FROM description_counts
    ), observed_products AS
    (
        SELECT DISTINCT stock_key FROM #TransactionIntegrity
    )
    SELECT o.stock_key, d.description AS canonical_description,
           CONVERT(BIT,CASE WHEN d.description_count > 1 THEN 1 ELSE 0 END) AS has_description_conflict,
           k.category AS product_category,
           CONVERT(BIT,CASE WHEN k.category = N'merchandise' THEN 1
                            WHEN k.category IS NOT NULL THEN 0 END) AS is_merchandise,
           CASE WHEN k.category IS NULL THEN N'unresolved' ELSE N'reviewed' END AS mapping_status
    INTO #ExpectedProducts
    FROM observed_products AS o
    LEFT JOIN ranked AS d ON d.stock_key=o.stock_key AND d.rn=1
    LEFT JOIN @ApprovedProductExceptions AS a ON a.stock_key=o.stock_key
    CROSS APPLY (VALUES(CASE WHEN a.decision_type='nonmerch' THEN a.category
                            WHEN a.decision_type='unresolved' THEN NULL
                            WHEN d.sale_frequency>0 OR a.decision_type='fallback' THEN N'merchandise'
                       END)) AS k(category);
    CREATE UNIQUE CLUSTERED INDEX IX_ExpectedProducts_key ON #ExpectedProducts(stock_key);

    SELECT @ProductCodes=COUNT_BIG(p.stock_code_key),
           @ReviewedProducts=COUNT_BIG(CASE WHEN CONVERT(VARBINARY(24),p.mapping_status)=CONVERT(VARBINARY(24),N'reviewed') THEN 1 END),
           @MerchandiseCodes=COUNT_BIG(CASE WHEN p.is_merchandise=1 THEN 1 END),
           @NonMerchandiseCodes=COUNT_BIG(CASE WHEN p.is_merchandise=0 THEN 1 END),
           @UnresolvedCodes=COUNT_BIG(CASE WHEN CONVERT(VARBINARY(24),p.mapping_status)=CONVERT(VARBINARY(24),N'unresolved') THEN 1 END),
           @DescriptionConflicts=COUNT_BIG(CASE WHEN p.has_description_conflict=1 THEN 1 END),
           @MissingDescriptions=COUNT_BIG(CASE WHEN p.stock_code_key IS NOT NULL AND p.canonical_description IS NULL THEN 1 END),
           @ProductMismatch=COUNT_BIG(CASE WHEN assessed.product_diff=1 THEN 1 END)
    FROM [clean].[product_mapping] AS p WITH (TABLOCK,HOLDLOCK)
    FULL OUTER JOIN #ExpectedProducts AS e ON p.stock_code_key=e.stock_key
    CROSS APPLY (SELECT CASE WHEN p.stock_code_key IS NULL OR e.stock_key IS NULL
               OR p.stock_code_key<>CONVERT(VARBINARY(40),p.stock_code)
               OR DATALENGTH(p.stock_code_key)<>DATALENGTH(p.stock_code)
               OR CONVERT(VARBINARY(20),p.mapping_version)<>CONVERT(VARBINARY(20),'P3.4-Product-v1')
               OR (e.mapping_status=N'reviewed' AND p.reviewed_at IS NULL)
               OR (e.mapping_status=N'unresolved' AND p.reviewed_at IS NOT NULL)
               OR EXISTS (SELECT CONVERT(VARBINARY(200),p.canonical_description),DATALENGTH(p.canonical_description),
                    p.has_description_conflict,CONVERT(VARBINARY(80),p.product_category),p.is_merchandise,CONVERT(VARBINARY(24),p.mapping_status)
                  EXCEPT SELECT CONVERT(VARBINARY(200),e.canonical_description),DATALENGTH(e.canonical_description),
                    e.has_description_conflict,CONVERT(VARBINARY(80),e.product_category),e.is_merchandise,CONVERT(VARBINARY(24),e.mapping_status)) THEN 1 ELSE 0 END AS product_diff) AS assessed;

    SELECT @CountryCodes=COUNT_BIG(c.source_country_key),
           @ReviewedCountries=COUNT_BIG(CASE WHEN CONVERT(VARBINARY(24),c.mapping_status)=CONVERT(VARBINARY(24),N'reviewed') THEN 1 END),
           @CountryMappingMismatch=COUNT_BIG(CASE WHEN assessed.country_diff=1 THEN 1 END)
    FROM [clean].[country_mapping] AS c WITH (TABLOCK,HOLDLOCK)
    FULL OUTER JOIN @ApprovedCountries AS e ON e.country_key=c.source_country_key
    CROSS APPLY (SELECT CASE WHEN c.source_country_key IS NULL OR e.country_key IS NULL
               OR c.source_country_key<>CONVERT(VARBINARY(100),c.source_country)
               OR DATALENGTH(c.source_country_key)<>DATALENGTH(c.source_country)
               OR CONVERT(VARBINARY(20),c.mapping_version)<>CONVERT(VARBINARY(20),'P3.4-Country-v1')
               OR CONVERT(VARBINARY(24),c.mapping_status)<>CONVERT(VARBINARY(24),N'reviewed') OR c.reviewed_at IS NULL
               OR EXISTS (SELECT CONVERT(VARBINARY(100),c.source_country),CONVERT(VARBINARY(200),c.standard_country),CONVERT(VARBINARY(100),c.standard_region)
                           EXCEPT SELECT CONVERT(VARBINARY(100),e.source_country),CONVERT(VARBINARY(200),e.standard_country),CONVERT(VARBINARY(100),e.standard_region)) THEN 1 ELSE 0 END AS country_diff) AS assessed;

    -- Stage 3.6.4: Recompute eligibility from independently classified rows,
    -- independently rebuilt product mappings and approved country definitions.
    SELECT t.raw_transaction_id, t.invoice_key, t.customer_id, t.quantity, t.signed_line_amount,
           f.sales, f.cancellation,
           CONVERT(BIT,CASE WHEN f.sales=1 AND t.customer_id IS NOT NULL THEN 1 ELSE 0 END) AS customer_kpi,
           t.is_sales_eligible AS stored_sales,t.is_cancellation_eligible AS stored_cancellation,
           t.is_customer_kpi_eligible AS stored_customer_kpi,
           CONVERT(BIT,CASE WHEN p.stock_code_key IS NULL OR ep.stock_key IS NULL THEN 1 ELSE 0 END) AS missing_product,
           CONVERT(BIT,CASE WHEN c.source_country_key IS NULL OR ec.country_key IS NULL THEN 1 ELSE 0 END) AS missing_country,
           CONVERT(BIT,CASE WHEN g.versions_match=0 THEN 1 ELSE 0 END) AS mapping_mismatch,
           CONVERT(BIT,CASE WHEN CONVERT(VARBINARY(20),t.cleaning_rule_version)<>CONVERT(VARBINARY(20),'P3.5-Eligibility-v1') THEN 1 ELSE 0 END) AS rule_mismatch,
           CONVERT(BIT,CASE WHEN t.stock_code_key<>i.stock_key OR DATALENGTH(t.stock_code_key)<>DATALENGTH(t.stock_code) THEN 1 ELSE 0 END) AS stock_key_mismatch
    INTO #ExpectedFlags
    FROM [clean].[retail_transactions] AS t
    JOIN #TransactionIntegrity AS i ON i.raw_transaction_id=t.raw_transaction_id
    LEFT JOIN #ExpectedProducts AS ep ON ep.stock_key=i.stock_key
    LEFT JOIN @ApprovedCountries AS ec ON ec.country_key=i.country_key
    LEFT JOIN [clean].[product_mapping] AS p ON p.stock_code_key=t.stock_code_key
    LEFT JOIN [clean].[country_mapping] AS c ON c.source_country_key=t.source_country_key
    CROSS APPLY (VALUES(CASE WHEN p.stock_code_key IS NOT NULL AND c.source_country_key IS NOT NULL
                AND CONVERT(VARBINARY(20),t.product_mapping_version)=CONVERT(VARBINARY(20),p.mapping_version)
                AND CONVERT(VARBINARY(20),t.country_mapping_version)=CONVERT(VARBINARY(20),c.mapping_version)
                AND CONVERT(VARBINARY(20),p.mapping_version)=CONVERT(VARBINARY(20),'P3.4-Product-v1')
                AND CONVERT(VARBINARY(20),c.mapping_version)=CONVERT(VARBINARY(20),'P3.4-Country-v1') THEN 1 ELSE 0 END)) AS g(versions_match)
    CROSS APPLY (VALUES(CASE WHEN ep.is_merchandise=1 AND ec.country_key IS NOT NULL
                AND CONVERT(VARBINARY(24),p.mapping_status)=CONVERT(VARBINARY(24),N'reviewed') AND p.is_merchandise=1
                AND CONVERT(VARBINARY(24),c.mapping_status)=CONVERT(VARBINARY(24),N'reviewed') AND g.versions_match=1 THEN 1 ELSE 0 END)) AS gate(valid)
    CROSS APPLY (VALUES(
        CONVERT(BIT,CASE WHEN gate.valid=1 AND i.expected_category='potential_sale'
            AND DATALENGTH(t.invoice)>0 AND PATINDEX(N'%[^0-9]%',(t.invoice+N'0') COLLATE Latin1_General_100_BIN2)=0 THEN 1 ELSE 0 END),
        CONVERT(BIT,CASE WHEN gate.valid=1 AND i.expected_category='potential_cancellation'
            AND UNICODE(LEFT(t.invoice,1))=67 AND DATALENGTH(t.invoice)>2
            AND PATINDEX(N'%[^0-9]%',(SUBSTRING(t.invoice,2,20)+N'0') COLLATE Latin1_General_100_BIN2)=0 THEN 1 ELSE 0 END)
    )) AS f(sales,cancellation);
    CREATE UNIQUE CLUSTERED INDEX IX_ExpectedFlags_id ON #ExpectedFlags(raw_transaction_id);

    SELECT @MissingProductLinks=COUNT_BIG(CASE WHEN missing_product=1 THEN 1 END),
           @MissingCountryLinks=COUNT_BIG(CASE WHEN missing_country=1 THEN 1 END),
           @MappingMismatch=COUNT_BIG(CASE WHEN mapping_mismatch=1 THEN 1 END),
           @RuleMismatch=COUNT_BIG(CASE WHEN rule_mismatch=1 THEN 1 END),
           @StockKeyMismatch=COUNT_BIG(CASE WHEN stock_key_mismatch=1 THEN 1 END),
           @FlagMismatch=COUNT_BIG(CASE WHEN sales<>stored_sales OR cancellation<>stored_cancellation OR customer_kpi<>stored_customer_kpi THEN 1 END),
           @FlagConflicts=COUNT_BIG(CASE WHEN stored_sales=1 AND stored_cancellation=1 THEN 1 END),
           @CustomerViolations=COUNT_BIG(CASE WHEN stored_customer_kpi=1 AND (stored_sales=0 OR customer_id IS NULL) THEN 1 END),
           @EligibleSales=COUNT_BIG(CASE WHEN stored_sales=1 THEN 1 END),
           @EligibleCancels=COUNT_BIG(CASE WHEN stored_cancellation=1 THEN 1 END),
           @EligibleCustomers=COUNT_BIG(CASE WHEN stored_customer_kpi=1 THEN 1 END),
           @Ineligible=COUNT_BIG(CASE WHEN stored_sales=0 AND stored_cancellation=0 THEN 1 END),
           @Gross=COALESCE(SUM(CASE WHEN stored_sales=1 THEN signed_line_amount END),0),
           @CancelValue=COALESCE(SUM(CASE WHEN stored_cancellation=1 THEN -signed_line_amount END),0)
    FROM #ExpectedFlags;
    SET @Net=CONVERT(DECIMAL(28,4),@Gross)-CONVERT(DECIMAL(28,4),@CancelValue);
    INSERT INTO @ActualEligibility
    SELECT stored_sales,stored_cancellation,stored_customer_kpi,COUNT_BIG(*),COUNT_BIG(DISTINCT invoice_key),
           COUNT_BIG(DISTINCT customer_id),SUM(CONVERT(BIGINT,quantity)),SUM(signed_line_amount)
    FROM #ExpectedFlags GROUP BY stored_sales,stored_cancellation,stored_customer_kpi;
    SELECT @EligibilityGroupMismatch=COUNT_BIG(*) FROM
    (SELECT * FROM @ActualEligibility EXCEPT SELECT * FROM @ExpectedEligibility) AS a;
    SELECT @EligibilityGroupMismatch=@EligibilityGroupMismatch+COUNT_BIG(*) FROM
    (SELECT * FROM @ExpectedEligibility EXCEPT SELECT * FROM @ActualEligibility) AS a;

    -- Stage 3.6.5: Validate the actual analytical view, including row grain,
    -- source lineage, mapping metadata, invoice timestamps and period flags.
    SELECT invoice_key,MIN(invoice_date) AS first_timestamp,MAX(invoice_date) AS last_timestamp
    INTO #InvoiceTimes FROM #TransactionIntegrity GROUP BY invoice_key;
    CREATE UNIQUE CLUSTERED INDEX IX_InvoiceTimes_key ON #InvoiceTimes(invoice_key);
    SELECT @ExpectedPartialRows=COUNT_BIG(CASE WHEN invoice_date>='20111201' AND invoice_date<'20111210' THEN 1 END)
    FROM #TransactionIntegrity;

    SELECT @ViewRows=COUNT_BIG(v.raw_transaction_id), @ViewDistinct=COUNT_BIG(DISTINCT v.raw_transaction_id),
           @ViewMissing=COUNT_BIG(CASE WHEN t.raw_transaction_id IS NOT NULL AND v.raw_transaction_id IS NULL THEN 1 END),
           @ViewUnexpected=COUNT_BIG(CASE WHEN t.raw_transaction_id IS NULL AND v.raw_transaction_id IS NOT NULL THEN 1 END),
           @ViewAmount=COALESCE(SUM(v.signed_line_amount),0),
           @ViewPartialRows=COUNT_BIG(CASE WHEN v.is_partial_reporting_period=1 THEN 1 END),
           @ViewValueMismatch=COUNT_BIG(CASE WHEN assessed.value_diff=1 THEN 1 END),
           @ViewFlagMismatch=COUNT_BIG(CASE WHEN assessed.flag_diff=1 THEN 1 END),
           @ViewTimestampMismatch=COUNT_BIG(CASE WHEN assessed.timestamp_diff=1 THEN 1 END),
           @ViewPeriodMismatch=COUNT_BIG(CASE WHEN assessed.period_diff=1 THEN 1 END),
           @ViewLineageMismatch=COUNT_BIG(CASE WHEN assessed.lineage_diff=1 THEN 1 END),
           @ViewMappingMismatch=COUNT_BIG(CASE WHEN assessed.mapping_diff=1 THEN 1 END)
    FROM [clean].[vw_retail_transactions] AS v
    FULL OUTER JOIN [clean].[retail_transactions] AS t ON t.raw_transaction_id=v.raw_transaction_id
    LEFT JOIN #ExpectedFlags AS f ON f.raw_transaction_id=t.raw_transaction_id
    LEFT JOIN #TransactionIntegrity AS i ON i.raw_transaction_id=t.raw_transaction_id
    LEFT JOIN #InvoiceTimes AS it ON it.invoice_key=i.invoice_key
    LEFT JOIN [raw].[retail_transactions] AS r ON r.raw_transaction_id=t.raw_transaction_id
    LEFT JOIN #ExpectedProducts AS ep ON ep.stock_key=i.stock_key
    LEFT JOIN @ApprovedCountries AS ec ON ec.country_key=i.country_key
    CROSS APPLY (SELECT
        CASE WHEN v.raw_transaction_id IS NOT NULL AND t.raw_transaction_id IS NOT NULL AND EXISTS
               (SELECT CONVERT(VARBINARY(40),v.invoice),v.invoice_key,CONVERT(VARBINARY(40),v.stock_code),v.stock_code_key,
                       v.quantity,v.unit_price,v.signed_line_amount,v.invoice_date,v.customer_id,v.is_unknown_customer,
                       CONVERT(VARBINARY(100),v.source_country),v.source_country_key,CONVERT(VARBINARY(40),v.transaction_category),
                       v.quantity_outlier_flag,v.price_outlier_flag,CONVERT(VARBINARY(20),v.cleaning_rule_version),v.processed_at
                EXCEPT SELECT CONVERT(VARBINARY(40),t.invoice),t.invoice_key,CONVERT(VARBINARY(40),t.stock_code),t.stock_code_key,
                       t.quantity,t.unit_price,t.signed_line_amount,t.invoice_date,t.customer_id,CONVERT(BIT,CASE WHEN t.customer_id IS NULL THEN 1 ELSE 0 END),
                       CONVERT(VARBINARY(100),t.source_country),t.source_country_key,CONVERT(VARBINARY(40),t.transaction_category),
                       t.quantity_outlier_flag,t.price_outlier_flag,CONVERT(VARBINARY(20),t.cleaning_rule_version),t.processed_at) THEN 1 ELSE 0 END AS value_diff,
        CASE WHEN v.raw_transaction_id IS NOT NULL AND t.raw_transaction_id IS NOT NULL AND EXISTS
               (SELECT v.is_sales_eligible,v.is_cancellation_eligible,v.is_customer_kpi_eligible,
                       v.stored_is_sales_eligible,v.stored_is_cancellation_eligible,v.stored_is_customer_kpi_eligible
                EXCEPT SELECT f.sales,f.cancellation,f.customer_kpi,t.is_sales_eligible,t.is_cancellation_eligible,t.is_customer_kpi_eligible) THEN 1 ELSE 0 END AS flag_diff,
        CASE WHEN v.raw_transaction_id IS NOT NULL AND t.raw_transaction_id IS NOT NULL AND EXISTS
               (SELECT v.earliest_retained_invoice_timestamp,v.has_multiple_invoice_timestamps
                EXCEPT SELECT it.first_timestamp,CONVERT(BIT,CASE WHEN it.first_timestamp<>it.last_timestamp THEN 1 ELSE 0 END)) THEN 1 ELSE 0 END AS timestamp_diff,
        CASE WHEN v.raw_transaction_id IS NOT NULL AND t.raw_transaction_id IS NOT NULL AND EXISTS
               (SELECT v.is_partial_reporting_period EXCEPT SELECT CONVERT(BIT,CASE WHEN t.invoice_date>='20111201' AND t.invoice_date<'20111210' THEN 1 ELSE 0 END)) THEN 1 ELSE 0 END AS period_diff,
        CASE WHEN v.raw_transaction_id IS NOT NULL AND t.raw_transaction_id IS NOT NULL AND EXISTS
               (SELECT CONVERT(VARBINARY(510),v.source_file),CONVERT(VARBINARY(256),v.source_sheet),v.source_row_num,
                       CONVERT(VARBINARY(200),v.original_description),v.is_description_missing
                EXCEPT SELECT CONVERT(VARBINARY(510),r.source_file),CONVERT(VARBINARY(256),r.source_sheet),r.source_row_num,
                       CONVERT(VARBINARY(200),r.[description]),CONVERT(BIT,CASE WHEN r.[description] IS NULL THEN 1 ELSE 0 END)) THEN 1 ELSE 0 END AS lineage_diff,
        CASE WHEN v.raw_transaction_id IS NOT NULL AND t.raw_transaction_id IS NOT NULL AND EXISTS
               (SELECT CONVERT(VARBINARY(200),v.canonical_description),v.has_description_conflict,CONVERT(VARBINARY(80),v.product_category),v.is_merchandise,
                       CONVERT(VARBINARY(24),v.product_mapping_status),CONVERT(VARBINARY(20),v.product_mapping_version),CONVERT(VARBINARY(20),v.applied_product_mapping_version),
                       CONVERT(VARBINARY(200),v.standard_country),CONVERT(VARBINARY(100),v.standard_region),CONVERT(VARBINARY(24),v.country_mapping_status),
                       CONVERT(VARBINARY(20),v.country_mapping_version),CONVERT(VARBINARY(20),v.applied_country_mapping_version),v.mapping_versions_match
                EXCEPT SELECT CONVERT(VARBINARY(200),ep.canonical_description),ep.has_description_conflict,CONVERT(VARBINARY(80),ep.product_category),ep.is_merchandise,
                       CONVERT(VARBINARY(24),ep.mapping_status),CONVERT(VARBINARY(20),'P3.4-Product-v1'),CONVERT(VARBINARY(20),t.product_mapping_version),
                       CONVERT(VARBINARY(200),ec.standard_country),CONVERT(VARBINARY(100),ec.standard_region),CONVERT(VARBINARY(24),N'reviewed'),
                       CONVERT(VARBINARY(20),'P3.4-Country-v1'),CONVERT(VARBINARY(20),t.country_mapping_version),CONVERT(BIT,CASE WHEN f.mapping_mismatch=0 THEN 1 ELSE 0 END)) THEN 1 ELSE 0 END AS mapping_diff
    ) AS assessed;


    DROP TABLE IF EXISTS #InvoiceTimes;
    DROP TABLE IF EXISTS #ExpectedFlags;
    DROP TABLE IF EXISTS #ExpectedProducts;
    DROP TABLE IF EXISTS #TransactionIntegrity;

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    DROP TABLE IF EXISTS #InvoiceTimes;
    DROP TABLE IF EXISTS #ExpectedFlags;
    DROP TABLE IF EXISTS #ExpectedProducts;
    DROP TABLE IF EXISTS #TransactionIntegrity;
    THROW;
END CATCH;

-- Narrowing before subtraction preserves scale; source totals remain exact.
DECLARE @RecordDifference BIGINT = @RawRecords - @CleanRecords - @ExcludedRecords,
        @QuantityDifference BIGINT = @RawQuantity - @CleanQuantity - @ExcludedQuantity,
        @AmountDifference DECIMAL(30,4) =
            CONVERT(DECIMAL(28,4), @RawAmount) - CONVERT(DECIMAL(28,4), @CleanAmount)
            - CONVERT(DECIMAL(28,4), @ExcludedAmount);


-- Evaluate acceptance predicates once; reuse in the detailed and consolidated reports.
INSERT INTO @QA VALUES
    (1,'3.6.1',N'Record reconciliation',CASE WHEN @RawRecords = 1067371 AND @CleanRecords = 1044848
              AND @ExcludedRecords = 22523 AND @RecordDifference = 0 THEN 'PASS' ELSE 'FAIL' END),
    (1,'3.6.1',N'Quantity reconciliation',CASE WHEN @RawQuantity = 10608492 AND @CleanQuantity = 10441844
              AND @ExcludedQuantity = 166648 AND @QuantityDifference = 0 THEN 'PASS' ELSE 'FAIL' END),
    (1,'3.6.1',N'Financial reconciliation',CASE WHEN @RawAmount = 19287250.5680 AND @CleanAmount = 18909762.1180
              AND @ExcludedAmount = 377488.4500 AND @AmountDifference = 0 THEN 'PASS' ELSE 'FAIL' END),
    (2,'3.6.1',N'Lineage integrity',CASE WHEN @AuditRecords = 1067371 AND @AuditRecords = @RawRecords
              AND @MissingAudit = 0 AND @OrphanAudit = 0 AND @OrphanClean = 0
              AND @DuplicateRaw = 0 AND @DuplicateAudit = 0 AND @DuplicateClean = 0
              AND @RetainedWithoutClean = 0 AND @ExcludedWithClean = 0
              AND @CleanWithoutRetained = 0 AND @DispositionMismatches = 0
              AND @InvalidDispositions = 0 AND @InvalidReasons = 0
              AND @AuditVersionMismatches = 0 AND @InvalidReferences = 0
              AND @ReusedTargets = 0 THEN 'PASS' ELSE 'FAIL' END),
    (3,'3.6.1',N'Attribute preservation',CASE WHEN @CleanRecords = 1044848 AND @MatchedRaw = @CleanRecords
              AND @MissingRaw = 0 AND @AttributeMismatch = 0 THEN 'PASS' ELSE 'FAIL' END),
    (4,'3.6.2',N'Transaction categories',CASE WHEN @CleanRecords = 1044848 AND @CategoryMismatches = 0 THEN 'PASS' ELSE 'FAIL' END),
    (5,'3.6.2',N'Invoice integrity',CASE WHEN @DistinctInvoices = 53628
         AND @InvoiceCustomerConflicts = 0
         AND @InvoiceCountryConflicts = 0
         AND @MultipleDateInvoices = 0
         AND @InvoiceKeyMismatches = 0
         AND @CountryKeyMismatches = 0
         AND @MultipleTimestampInvoices = @SameDateMultipleTimestampInvoices THEN 'PASS' ELSE 'FAIL' END),
    (6,'3.6.2',N'Outlier integrity',CASE WHEN @PotentialSaleRecords = 1019654
         AND @QuantityQ1 = 1 AND @QuantityMedian = 3 AND @QuantityQ3 = 11
         AND @QuantityIqr = 10
         AND @QuantityLowerBound = -14 AND @QuantityUpperBound = 26
         AND @PriceQ1 = 1.25 AND @PriceMedian = 2.10 AND @PriceQ3 = 4.13
         AND @PriceIqr = 2.88
         AND @PriceLowerBound = -3.07 AND @PriceUpperBound = 8.45
         AND @QuantityOnlyOutliers = 53032
         AND @PriceOnlyOutliers = 78838
         AND @BothOutliers = 598
         AND @OutlierFlagMismatches = 0
         AND @FlagsOutsidePotentialSales = 0 THEN 'PASS' ELSE 'FAIL' END),
    (7,'3.6.3',N'Product mapping',CASE WHEN @ProductCodes=5305 AND @ReviewedProducts=4931 AND @MerchandiseCodes=4908
                 AND @NonMerchandiseCodes=23 AND @UnresolvedCodes=374 AND @DescriptionConflicts=1232
                 AND @MissingDescriptions=355 AND @ProductMismatch=0 AND @MissingProductLinks=0 AND @StockKeyMismatch=0 THEN 'PASS' ELSE 'FAIL' END),
    (8,'3.6.3',N'Country mapping',CASE WHEN @CountryCodes=43 AND @ReviewedCountries=43 AND @CountryMappingMismatch=0 AND @MissingCountryLinks=0 THEN 'PASS' ELSE 'FAIL' END),
    (10,'3.6.4',N'Eligibility and commercial baseline',CASE WHEN @EligibleSales=1014994 AND @EligibleCancels=17970 AND @EligibleCustomers=788113 AND @Ineligible=11884
                 AND @Gross=19699566.1270 AND @CancelValue=719642.6600 AND @Net=18979923.4670
                 AND @FlagMismatch=0 AND @FlagConflicts=0 AND @CustomerViolations=0 AND @MappingMismatch=0
                 AND @RuleMismatch=0 AND @EligibilityGroupMismatch=0 THEN 'PASS' ELSE 'FAIL' END),
    (11,'3.6.5',N'Analytical view',CASE WHEN @ViewRows=1044848 AND @ViewDistinct=@ViewRows AND @ViewMissing=0 AND @ViewUnexpected=0
                 AND @ViewAmount=@CleanAmount AND @ViewValueMismatch=0 AND @ViewFlagMismatch=0
                 AND @ViewTimestampMismatch=0 AND @ViewPeriodMismatch=0 AND @ViewPartialRows=@ExpectedPartialRows
                 AND @ViewLineageMismatch=0 AND @ViewMappingMismatch=0 THEN 'PASS' ELSE 'FAIL' END);

-- ============================================================================
-- Result set 1: Financial and record reconciliation
-- Narrowing before subtraction preserves scale; source totals remain exact.
-- ============================================================================
SELECT
    @RawRecords AS [raw_records], @CleanRecords AS [clean_records],
    @ExcludedRecords AS [deduplication_excluded_records],
    @RecordDifference AS [record_count_difference],
    @RawQuantity AS [raw_signed_quantity], @CleanQuantity AS [clean_signed_quantity],
    @ExcludedQuantity AS [deduplication_excluded_signed_quantity],
    @QuantityDifference AS [signed_quantity_difference],
    @RawAmount AS [raw_signed_amount], @CleanAmount AS [clean_signed_amount],
    @ExcludedAmount AS [deduplication_excluded_signed_amount],
    @AmountDifference AS [signed_amount_difference],
    (SELECT status FROM @QA WHERE control_name=N'Record reconciliation') AS [record_count_check],
    (SELECT status FROM @QA WHERE control_name=N'Quantity reconciliation') AS [signed_quantity_check],
    (SELECT status FROM @QA WHERE control_name=N'Financial reconciliation') AS [signed_amount_check];

-- ============================================================================
-- Result set 2: Record-level lineage and duplicate-reference integrity
-- Counts overlap where one identity violates multiple controls.
-- ============================================================================
SELECT
    @AuditRecords AS [audit_records],
    @MissingAudit AS [raw_records_missing_audit],
    @OrphanAudit AS [orphan_audit_records], @OrphanClean AS [orphan_clean_records],
    @DuplicateRaw AS [duplicate_raw_identities],
    @DuplicateAudit AS [duplicate_audit_identities],
    @DuplicateClean AS [duplicate_clean_identities],
    @RetainedWithoutClean AS [retained_audit_without_clean_record],
    @ExcludedWithClean AS [excluded_audit_with_clean_record],
    @CleanWithoutRetained AS [clean_record_without_retained_audit],
    @DispositionMismatches AS [audit_disposition_mismatches],
    @InvalidDispositions AS [invalid_audit_dispositions],
    @InvalidReasons AS [invalid_audit_reason_codes],
    @AuditVersionMismatches AS [audit_version_mismatches],
    @InvalidReferences AS [invalid_duplicate_references],
    @ReusedTargets AS [reused_duplicate_target_identities],
    (SELECT status FROM @QA WHERE control_name=N'Lineage integrity') AS [lineage_check];

-- ============================================================================
-- Result set 3: Retained attribute preservation
-- Missing raw identities are reported separately from attribute mismatches.
-- ============================================================================
SELECT
    @CleanRecords AS [retained_clean_records],
    @MatchedRaw AS [matched_raw_records], @MissingRaw AS [clean_records_missing_raw],
    @InvoiceMismatch AS [invoice_mismatches],
    @StockMismatch AS [stock_code_mismatches],
    @QuantityMismatch AS [quantity_mismatches],
    @PriceMismatch AS [unit_price_mismatches],
    @DateMismatch AS [invoice_date_mismatches],
    @CustomerMismatch AS [customer_id_mismatches],
    @CountryMismatch AS [source_country_mismatches],
    @AmountMismatch AS [signed_line_amount_mismatches],
    @AttributeMismatch AS [records_with_attribute_mismatches],
    (SELECT status FROM @QA WHERE control_name=N'Attribute preservation') AS [attribute_preservation_check];

-- ============================================================================
-- Result set 4: Independently derived transaction category accuracy
-- ============================================================================
SELECT
    @CleanRecords AS [classified_records],
    @CategoryMismatches AS [transaction_category_mismatches],
    (SELECT status FROM @QA WHERE control_name=N'Transaction categories') AS [transaction_category_check];

-- ============================================================================
-- Result set 5: Invoice-level integrity
-- Multiple timestamps on the same calendar date are informational, not errors.
-- ============================================================================
SELECT
    @DistinctInvoices AS [distinct_invoices],
    @InvoiceCustomerConflicts AS [customer_identity_conflicts],
    @InvoiceCountryConflicts AS [invoice_country_conflicts],
    @MultipleDateInvoices AS [multiple_calendar_date_invoices],
    @MultipleTimestampInvoices AS [multiple_timestamp_invoices],
    @SameDateMultipleTimestampInvoices AS [same_date_multiple_timestamp_invoices],
    @InvoiceKeyMismatches AS [invoice_key_mismatches],
    @CountryKeyMismatches AS [country_key_mismatches],
    (SELECT status FROM @QA WHERE control_name=N'Invoice integrity') AS [invoice_integrity_check];

-- ============================================================================
-- Result set 6: Independently recomputed IQR thresholds and outlier integrity
-- ============================================================================
SELECT
    @PotentialSaleRecords AS [potential_sale_records],
    @QuantityQ1 AS [quantity_q1],
    @QuantityMedian AS [quantity_median],
    @QuantityQ3 AS [quantity_q3],
    @QuantityIqr AS [quantity_iqr],
    @QuantityLowerBound AS [quantity_lower_bound],
    @QuantityUpperBound AS [quantity_upper_bound],
    @PriceQ1 AS [unit_price_q1],
    @PriceMedian AS [unit_price_median],
    @PriceQ3 AS [unit_price_q3],
    @PriceIqr AS [unit_price_iqr],
    @PriceLowerBound AS [unit_price_lower_bound],
    @PriceUpperBound AS [unit_price_upper_bound],
    @QuantityOnlyOutliers AS [quantity_only_outliers],
    @PriceOnlyOutliers AS [price_only_outliers],
    @BothOutliers AS [quantity_and_price_outliers],
    @QuantityOnlyOutliers + @PriceOnlyOutliers + @BothOutliers
        AS [total_outlier_records],
    @OutlierFlagMismatches AS [outlier_flag_mismatches],
    @FlagsOutsidePotentialSales AS [non_potential_sale_records_with_outlier_flags],
    (SELECT status FROM @QA WHERE control_name=N'Outlier integrity') AS [outlier_integrity_check];

-- Result set 7: Product mapping completeness and correctness
SELECT @ProductCodes AS product_codes,@ReviewedProducts AS reviewed_products,
       @MerchandiseCodes AS merchandise_codes,@NonMerchandiseCodes AS non_merchandise_codes,
       @UnresolvedCodes AS unresolved_codes,@DescriptionConflicts AS description_conflicts,
       @MissingDescriptions AS missing_canonical_descriptions,@ProductMismatch AS product_mapping_mismatches,
       @MissingProductLinks AS transactions_missing_product_mapping,@StockKeyMismatch AS stock_key_mismatches,
       (SELECT status FROM @QA WHERE control_name=N'Product mapping') AS product_mapping_check;

-- Result set 8: Country mapping completeness and correctness
SELECT @CountryCodes AS country_codes,@ReviewedCountries AS reviewed_countries,
       @CountryMappingMismatch AS country_mapping_mismatches,@MissingCountryLinks AS transactions_missing_country_mapping,
       (SELECT status FROM @QA WHERE control_name=N'Country mapping') AS country_mapping_check;

-- Result set 9: Persisted eligibility combinations (full retained dataset).
-- Distinct invoice/customer counts are NOT additive between combinations.
SELECT sales AS is_sales_eligible,cancellation AS is_cancellation_eligible,customer_kpi AS is_customer_kpi_eligible,
       records AS transaction_count,invoices AS distinct_invoices,known_customers AS distinct_known_customers,
       quantity AS signed_quantity,amount AS signed_amount
FROM @ActualEligibility ORDER BY sales DESC,cancellation DESC,customer_kpi DESC;

-- Result set 10: Row-level eligibility controls and commercial reconciliation.
SELECT @EligibleSales AS sales_eligible_records,@EligibleCancels AS cancellation_eligible_records,
       @EligibleCustomers AS customer_kpi_eligible_records,@Ineligible AS commercially_ineligible_records,
       @Gross AS gross_merchandise_revenue,@CancelValue AS cancellation_value,@Net AS net_merchandise_revenue,
       @FlagMismatch AS eligibility_flag_mismatches,@FlagConflicts AS sales_cancellation_conflicts,
       @CustomerViolations AS customer_eligibility_violations,@MappingMismatch AS mapping_version_mismatches,
       @RuleMismatch AS cleaning_rule_version_mismatches,@EligibilityGroupMismatch AS eligibility_group_differences,
       (SELECT status FROM @QA WHERE control_name=N'Eligibility and commercial baseline') AS eligibility_check;

-- Result set 11: Analytical view validation.
SELECT @ViewRows AS view_records,@ViewDistinct AS distinct_view_identities,@ViewMissing AS missing_view_records,
       @ViewUnexpected AS unexpected_view_records,@ViewAmount AS view_signed_amount,
       @ViewValueMismatch AS value_mismatches,@ViewFlagMismatch AS eligibility_mismatches,
       @ViewTimestampMismatch AS invoice_timestamp_mismatches,@ViewPeriodMismatch AS partial_period_flag_mismatches,
       @ViewPartialRows AS view_partial_period_records,@ExpectedPartialRows AS expected_partial_period_records,
       @ViewLineageMismatch AS source_lineage_mismatches,@ViewMappingMismatch AS mapping_metadata_mismatches,
       (SELECT status FROM @QA WHERE control_name=N'Analytical view') AS analytical_view_check;

-- Result set 12: Consolidated acceptance report (3.6.6).
SELECT result_set,stage,control_name,status FROM @QA
UNION ALL
SELECT 12,'3.6.6',N'OVERALL CLEAN-LAYER VALIDATION',CASE WHEN EXISTS (SELECT 1 FROM @QA WHERE status<>'PASS') THEN 'FAIL' ELSE 'PASS' END
ORDER BY result_set,control_name;
-- Publication is a separate manual step after reviewing actual results.
IF EXISTS (SELECT 1 FROM @QA WHERE status<>'PASS')
    THROW 51610,N'One or more clean-layer validation controls failed; review the result sets.',1;
GO
