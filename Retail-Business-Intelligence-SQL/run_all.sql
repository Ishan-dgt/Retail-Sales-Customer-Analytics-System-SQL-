-- =====================================================================
-- run_all.sql  -  builds the ENTIRE project database in one go
-- For the mysql command-line client (MySQL Workbench does not support
-- SOURCE; there, open and run the files one by one in the order below).
--
--   cd Retail-Business-Intelligence-SQL
--   mysql -u root -p < run_all.sql
-- =====================================================================
SOURCE database/create_database.sql;
SOURCE database/create_tables.sql;
SOURCE database/insert_data.sql;
SOURCE views/create_views.sql;
SOURCE triggers/create_triggers.sql;
SOURCE procedures/sp_place_order.sql;
SOURCE procedures/sp_process_return.sql;
SOURCE procedures/sp_customer_summary.sql;
SOURCE procedures/sp_monthly_sales_report.sql;
SOURCE procedures/sp_refresh_rfm_segments.sql;
SOURCE triggers/trigger_tests.sql;
