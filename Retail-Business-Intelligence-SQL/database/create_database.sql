-- =====================================================================
-- create_database.sql
-- Project : Enterprise Retail Sales, Customer Analytics & BI System
-- Engine  : MySQL 8.0+
-- Purpose : Creates the project database. Run this FIRST.
-- WARNING : DROP DATABASE removes any existing retail_bi database.
-- =====================================================================
DROP DATABASE IF EXISTS retail_bi;

CREATE DATABASE retail_bi
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_0900_ai_ci;

USE retail_bi;

SELECT DATABASE() AS active_database, VERSION() AS mysql_version;
