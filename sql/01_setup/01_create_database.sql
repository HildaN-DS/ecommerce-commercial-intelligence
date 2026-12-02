-- ============================================================================
-- 1. Environment Inspection
-- Purpose: Establish SQL Server version, edition, instance, current database 
--          context, and existing databases prior to creating project objects.
-- ============================================================================

-- A1: SQL Server version
SELECT @@VERSION AS SqlServerVersion;

-- A2: SQL Server edition (e.g., Developer, Express, Standard, Enterprise)
SELECT SERVERPROPERTY('Edition') AS SqlServerEdition;

-- A3: SQL Server instance name (returns NULL if using the default unnamed instance)
SELECT 
    @@SERVERNAME AS FullServerName,
    SERVERPROPERTY('InstanceName') AS InstanceName;

-- A4: Current database context before setup
SELECT DB_NAME() AS CurrentDatabase;

-- A5: Existing database names on the instance
SELECT 
    database_id,
    name AS DatabaseName,
    state_desc AS DatabaseState
FROM sys.databases
ORDER BY database_id;
GO


-- ============================================================================
-- 2. Idempotent Database Creation
-- Purpose: Create the EcommerceAnalytics database if it does not already exist
--          and switch the active session context to the new database.
-- ============================================================================

-- B1: Create the database safely without overwriting existing data
IF DB_ID('EcommerceAnalytics') IS NULL
BEGIN
    CREATE DATABASE EcommerceAnalytics;
END;
GO

-- B2: Change the active database context to the project database
USE EcommerceAnalytics;
GO


-- ============================================================================
-- 3. Idempotent Schema Creation
-- Purpose: Create raw, clean, and analytics schemas if they do not exist.
--          Dynamic SQL (EXEC) is used because CREATE SCHEMA must be the first
--          statement in a query batch.
-- ============================================================================

-- C1: Create the 'raw' schema (Original source transaction records)
IF SCHEMA_ID('raw') IS NULL
BEGIN
    EXEC('CREATE SCHEMA raw');
END;
GO

-- C2: Create the 'clean' schema (Validated and classified transaction records)
IF SCHEMA_ID('clean') IS NULL
BEGIN
    EXEC('CREATE SCHEMA clean');
END;
GO

-- C3: Create the 'analytics' schema (Analytical models and reporting objects)
IF SCHEMA_ID('analytics') IS NULL
BEGIN
    EXEC('CREATE SCHEMA analytics');
END;
GO


-- ============================================================================
-- 4. Final Verification
-- Purpose: Confirm the project database is online, session context is set
--          properly, and all three required schemas exist.
-- ============================================================================

-- B3: Verify that the database exists and is online
SELECT 
    database_id,
    name AS DatabaseName,
    state_desc AS DatabaseState,
    create_date AS CreatedDate
FROM sys.databases
WHERE name = 'EcommerceAnalytics';

-- B4: Confirm that the current session is using the correct database
SELECT DB_NAME() AS CurrentDatabase;

-- C4: Verify the three project schemas from the SQL Server system catalog
SELECT 
    s.schema_id,
    s.name AS SchemaName,
    p.name AS SchemaOwner
FROM sys.schemas s
INNER JOIN sys.database_principals p 
    ON s.principal_id = p.principal_id
WHERE s.name IN ('raw', 'clean', 'analytics')
ORDER BY s.schema_id;
GO
