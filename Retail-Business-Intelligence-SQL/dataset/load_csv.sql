-- =====================================================================
-- dataset/load_csv.sql   (OPTIONAL alternative to database/insert_data.sql)
-- Loads the CSV files into the empty tables created by create_tables.sql.
-- Start the client from the PROJECT ROOT so the relative paths resolve:
--   mysql --local-infile=1 -u root -p retail_bi < dataset/load_csv.sql
-- The server must allow it:  SET GLOBAL local_infile = 1;
-- NULLs are written as \N in the CSV files, which LOAD DATA understands.
-- =====================================================================
USE retail_bi;
SET FOREIGN_KEY_CHECKS = 0;

LOAD DATA LOCAL INFILE 'dataset/categories.csv' INTO TABLE Categories
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (category_id, category_name, parent_category_id);
LOAD DATA LOCAL INFILE 'dataset/products.csv' INTO TABLE Products
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (product_id, sku, product_name, category_id, brand, unit_price, cost_price, launch_date, is_active);
LOAD DATA LOCAL INFILE 'dataset/stores.csv' INTO TABLE Stores
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (store_id, store_name, city, state, region, opening_date, store_size_sqft);
LOAD DATA LOCAL INFILE 'dataset/employees.csv' INTO TABLE Employees
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (employee_id, first_name, last_name, email, job_title, store_id, manager_id, hire_date, salary);
LOAD DATA LOCAL INFILE 'dataset/customers.csv' INTO TABLE Customers
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (customer_id, first_name, last_name, email, phone, gender, date_of_birth, city, state, registration_date, acquisition_channel);
LOAD DATA LOCAL INFILE 'dataset/orders.csv' INTO TABLE Orders
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (order_id, customer_id, store_id, employee_id, order_date, order_status, sales_channel);
LOAD DATA LOCAL INFILE 'dataset/order_details.csv' INTO TABLE Order_Details
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (order_detail_id, order_id, product_id, quantity, unit_price, discount_pct);
LOAD DATA LOCAL INFILE 'dataset/payments.csv' INTO TABLE Payments
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (payment_id, order_id, payment_date, payment_method, amount, payment_status);
LOAD DATA LOCAL INFILE 'dataset/inventory.csv' INTO TABLE Inventory
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (inventory_id, store_id, product_id, quantity_on_hand, reorder_level, max_stock_level, last_restock_date);
LOAD DATA LOCAL INFILE 'dataset/returns.csv' INTO TABLE Returns
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (return_id, order_detail_id, return_date, quantity_returned, return_reason, refund_amount, return_status);

SET FOREIGN_KEY_CHECKS = 1;
SELECT 'Orders' AS table_name, COUNT(*) AS row_count FROM Orders
UNION ALL SELECT 'Order_Details', COUNT(*) FROM Order_Details
UNION ALL SELECT 'Returns', COUNT(*) FROM Returns;
