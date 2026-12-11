-- Project: E-commerce Commercial Intelligence
-- Phase 3: Negative-condition test of the country eligibility safeguard.
-- Dedicated session only. Temporary mapping changes are always rolled back.
-- Run during a maintenance window; the transaction can block other sessions.
USE [EcommerceAnalytics];
GO
SET NOCOUNT ON;
IF @@TRANCOUNT <> 0
BEGIN
    RAISERROR(N'Run in a dedicated session without an active transaction.', 16, 1);
    RETURN;
END;
SET IMPLICIT_TRANSACTIONS OFF;
SET XACT_ABORT ON;
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;

DECLARE @CountryKey VARBINARY(100) = CONVERT(VARBINARY(100), N'United Kingdom');
DECLARE @TestVersion VARCHAR(20) = 'QA-country-test-v1';
DECLARE @OriginalVersion VARCHAR(20), @OriginalReviewedAt DATETIME2(3);
DECLARE @OriginalStatus NVARCHAR(12);
DECLARE @Tests TABLE (
    test_name VARCHAR(40), view_records BIGINT,
    stored_sales BIGINT, stored_cancellations BIGINT, stored_customer BIGINT,
    published_sales BIGINT, published_cancellations BIGINT, published_customer BIGINT,
    version_mismatch_records BIGINT
);
DECLARE @Phase INT = 0;
BEGIN TRY
    BEGIN TRANSACTION;
    SELECT @OriginalVersion = [mapping_version],
           @OriginalStatus = [mapping_status], @OriginalReviewedAt = [reviewed_at]
    FROM [clean].[country_mapping] WITH (UPDLOCK, HOLDLOCK)
    WHERE [source_country_key] = @CountryKey;
    IF @OriginalVersion IS NULL OR @OriginalStatus IS NULL
       OR CONVERT(VARBINARY(24), @OriginalStatus) <> CONVERT(VARBINARY(24), N'reviewed')
       OR @OriginalVersion = @TestVersion
        THROW 51620, N'Expected reviewed country mapping not found.', 1;

    -- The baseline and two independent failure conditions use the same query.
    WHILE @Phase <= 2
    BEGIN
        IF @Phase = 1
        BEGIN
            SAVE TRANSACTION baseline_mapping;
            UPDATE [clean].[country_mapping]
            SET [mapping_status] = N'unreviewed', [reviewed_at] = NULL
            WHERE [source_country_key] = @CountryKey;
        END;
        IF @Phase = 2
        BEGIN
            ROLLBACK TRANSACTION baseline_mapping;
            UPDATE [clean].[country_mapping]
            SET [mapping_version] = @TestVersion
            WHERE [source_country_key] = @CountryKey;
        END;

        INSERT INTO @Tests
        SELECT CASE @Phase WHEN 0 THEN 'Baseline reviewed mapping'
                          WHEN 1 THEN 'Unreviewed country'
                          ELSE 'Country version mismatch' END,
               COUNT_BIG(*),
               COUNT_BIG(CASE WHEN [stored_is_sales_eligible] = 1 THEN 1 END),
               COUNT_BIG(CASE WHEN [stored_is_cancellation_eligible] = 1 THEN 1 END),
               COUNT_BIG(CASE WHEN [stored_is_customer_kpi_eligible] = 1 THEN 1 END),
               COUNT_BIG(CASE WHEN [is_sales_eligible] = 1 THEN 1 END),
               COUNT_BIG(CASE WHEN [is_cancellation_eligible] = 1 THEN 1 END),
               COUNT_BIG(CASE WHEN [is_customer_kpi_eligible] = 1 THEN 1 END),
               COUNT_BIG(CASE WHEN [mapping_versions_match] = 0 THEN 1 END)
        FROM [clean].[vw_retail_transactions]
        WHERE [source_country_key] = @CountryKey;
        SET @Phase += 1;
    END;
    -- No permanent change is committed, including on a successful test.
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;

-- Table variable results survive rollback. Both failure scenarios must
-- preserve row counts and stored flags while suppressing published flags.
SELECT t.*,
    CASE WHEN b.view_records > 0 AND b.stored_sales > 0
              AND b.stored_cancellations > 0 AND b.stored_customer > 0
              AND b.stored_sales = b.published_sales
              AND b.stored_cancellations = b.published_cancellations
              AND b.stored_customer = b.published_customer
              AND b.version_mismatch_records = 0
              AND t.view_records = b.view_records
              AND t.stored_sales = b.stored_sales
              AND t.stored_cancellations = b.stored_cancellations
              AND t.stored_customer = b.stored_customer
              AND (t.test_name = 'Baseline reviewed mapping'
                   OR (t.published_sales = 0 AND t.published_cancellations = 0
                       AND t.published_customer = 0
                       AND t.version_mismatch_records = CASE
                           WHEN t.test_name = 'Country version mismatch' THEN t.view_records
                           ELSE 0 END))
         THEN 'PASS' ELSE 'FAIL' END AS safeguard_check
FROM @Tests AS t
CROSS JOIN (SELECT * FROM @Tests WHERE test_name = 'Baseline reviewed mapping') AS b
ORDER BY CASE t.test_name WHEN 'Baseline reviewed mapping' THEN 0
                         WHEN 'Unreviewed country' THEN 1 ELSE 2 END;

SELECT CASE WHEN @@TRANCOUNT = 0 AND EXISTS (
    SELECT 1 FROM [clean].[country_mapping]
    WHERE [source_country_key] = @CountryKey
      AND CONVERT(VARBINARY(20), [mapping_version]) = CONVERT(VARBINARY(20), @OriginalVersion)
      AND CONVERT(VARBINARY(24), [mapping_status]) = CONVERT(VARBINARY(24), @OriginalStatus)
      AND ([reviewed_at] = @OriginalReviewedAt OR ([reviewed_at] IS NULL AND @OriginalReviewedAt IS NULL))
) THEN 'PASS' ELSE 'FAIL' END AS rollback_restoration_check;
GO
