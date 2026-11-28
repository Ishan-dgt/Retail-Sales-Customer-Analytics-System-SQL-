-- =====================================================================
-- create_tables.sql
-- Creates the 10 normalized tables (3NF) with PKs, FKs and constraints.
-- Run AFTER create_database.sql.
--
-- Table creation order respects foreign-key dependencies:
--   Categories -> Products -> Stores -> Employees -> Customers ->
--   Orders -> Order_Details -> Payments -> Inventory -> Returns
-- Notes
--   * CHECK constraints are enforced from MySQL 8.0.16 onward.
--   * Money columns use DECIMAL (never FLOAT) to avoid rounding errors.
--   * Order_Details.line_total is a GENERATED column, so it can never
--     disagree with quantity * unit_price * (1 - discount).
-- =====================================================================
USE retail_bi;

SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS Returns, Inventory, Payments, Order_Details, Orders,
                     Customers, Employees, Stores, Products, Categories;
SET FOREIGN_KEY_CHECKS = 1;

-- 1) Categories : two-level hierarchy (parent category -> sub-category)
CREATE TABLE Categories (
    category_id        INT UNSIGNED NOT NULL AUTO_INCREMENT,
    category_name      VARCHAR(60)  NOT NULL,
    parent_category_id INT UNSIGNED NULL,          -- NULL = top-level category
    PRIMARY KEY (category_id),
    CONSTRAINT uq_category_name UNIQUE (category_name),
    CONSTRAINT fk_category_parent FOREIGN KEY (parent_category_id)
        REFERENCES Categories (category_id) ON DELETE RESTRICT
) ENGINE = InnoDB;

-- 2) Products
CREATE TABLE Products (
    product_id   INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    sku          VARCHAR(20)   NOT NULL,
    product_name VARCHAR(120)  NOT NULL,
    category_id  INT UNSIGNED  NOT NULL,           -- leaf (sub) category
    brand        VARCHAR(50)   NOT NULL,
    unit_price   DECIMAL(10,2) NOT NULL,           -- current list price (INR)
    cost_price   DECIMAL(10,2) NOT NULL,           -- purchase cost (INR)
    launch_date  DATE          NOT NULL,
    is_active    TINYINT(1)    NOT NULL DEFAULT 1,
    PRIMARY KEY (product_id),
    CONSTRAINT uq_product_sku UNIQUE (sku),
    CONSTRAINT fk_product_category FOREIGN KEY (category_id)
        REFERENCES Categories (category_id),
    CONSTRAINT chk_product_price CHECK (unit_price > 0),
    CONSTRAINT chk_product_cost  CHECK (cost_price > 0 AND cost_price < unit_price),
    CONSTRAINT chk_product_active CHECK (is_active IN (0, 1))
) ENGINE = InnoDB;

-- 3) Stores
CREATE TABLE Stores (
    store_id        INT UNSIGNED NOT NULL AUTO_INCREMENT,
    store_name      VARCHAR(80)  NOT NULL,
    city            VARCHAR(50)  NOT NULL,
    state           VARCHAR(50)  NOT NULL,
    region          VARCHAR(10)  NOT NULL,
    opening_date    DATE         NOT NULL,
    store_size_sqft INT UNSIGNED NOT NULL,
    PRIMARY KEY (store_id),
    CONSTRAINT uq_store_name UNIQUE (store_name),
    CONSTRAINT chk_store_region CHECK (region IN ('North','South','East','West')),
    CONSTRAINT chk_store_size   CHECK (store_size_sqft > 0)
) ENGINE = InnoDB;

-- 4) Employees : self-referencing hierarchy (manager_id -> employee_id)
CREATE TABLE Employees (
    employee_id INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    first_name  VARCHAR(40)   NOT NULL,
    last_name   VARCHAR(40)   NOT NULL,
    email       VARCHAR(100)  NOT NULL,
    job_title   VARCHAR(50)   NOT NULL,
    store_id    INT UNSIGNED  NULL,                -- NULL = corporate / regional role
    manager_id  INT UNSIGNED  NULL,                -- NULL = top of the hierarchy
    hire_date   DATE          NOT NULL,
    salary      DECIMAL(12,2) NOT NULL,            -- annual salary (INR)
    PRIMARY KEY (employee_id),
    CONSTRAINT uq_employee_email UNIQUE (email),
    CONSTRAINT fk_employee_store   FOREIGN KEY (store_id)   REFERENCES Stores (store_id),
    CONSTRAINT fk_employee_manager FOREIGN KEY (manager_id) REFERENCES Employees (employee_id),
    CONSTRAINT chk_employee_salary CHECK (salary > 0)
) ENGINE = InnoDB;

-- 5) Customers
CREATE TABLE Customers (
    customer_id         INT UNSIGNED NOT NULL AUTO_INCREMENT,
    first_name          VARCHAR(40)  NOT NULL,
    last_name           VARCHAR(40)  NOT NULL,
    email               VARCHAR(100) NOT NULL,
    phone               VARCHAR(15)  NULL,         -- optional (NULL-handling demos)
    gender              CHAR(1)      NOT NULL,
    date_of_birth       DATE         NULL,         -- optional
    city                VARCHAR(50)  NOT NULL,
    state               VARCHAR(50)  NOT NULL,
    registration_date   DATE         NOT NULL,
    acquisition_channel VARCHAR(20)  NOT NULL,
    PRIMARY KEY (customer_id),
    CONSTRAINT uq_customer_email UNIQUE (email),
    CONSTRAINT chk_customer_gender  CHECK (gender IN ('M','F','O')),
    CONSTRAINT chk_customer_channel CHECK (acquisition_channel IN
        ('Organic','Referral','Social Media','Email Campaign','Walk-in')),
    CONSTRAINT chk_customer_dob CHECK (date_of_birth IS NULL OR date_of_birth < registration_date)
) ENGINE = InnoDB;

-- 6) Orders (header). The order value is NOT stored here: it is derived
--    from Order_Details (normalization - no redundant, derivable data).
CREATE TABLE Orders (
    order_id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
    customer_id  INT UNSIGNED NOT NULL,
    store_id     INT UNSIGNED NOT NULL,            -- store that sold / fulfilled it
    employee_id  INT UNSIGNED NOT NULL,            -- handling sales associate
    order_date   DATETIME     NOT NULL,
    order_status VARCHAR(12)  NOT NULL DEFAULT 'Pending',
    sales_channel VARCHAR(10) NOT NULL DEFAULT 'In-Store',
    PRIMARY KEY (order_id),
    CONSTRAINT fk_order_customer FOREIGN KEY (customer_id) REFERENCES Customers (customer_id),
    CONSTRAINT fk_order_store    FOREIGN KEY (store_id)    REFERENCES Stores (store_id),
    CONSTRAINT fk_order_employee FOREIGN KEY (employee_id) REFERENCES Employees (employee_id),
    CONSTRAINT chk_order_status  CHECK (order_status IN ('Completed','Cancelled','Pending')),
    CONSTRAINT chk_order_channel CHECK (sales_channel IN ('In-Store','Online'))
) ENGINE = InnoDB;

-- 7) Order_Details (line items)
CREATE TABLE Order_Details (
    order_detail_id INT UNSIGNED      NOT NULL AUTO_INCREMENT,
    order_id        INT UNSIGNED      NOT NULL,
    product_id      INT UNSIGNED      NOT NULL,
    quantity        SMALLINT UNSIGNED NOT NULL,
    unit_price      DECIMAL(10,2)     NOT NULL,    -- price at time of sale (snapshot)
    discount_pct    DECIMAL(5,2)      NOT NULL DEFAULT 0,
    line_total      DECIMAL(12,2) GENERATED ALWAYS AS
                    (ROUND(quantity * unit_price * (1 - discount_pct / 100), 2)) STORED,
    PRIMARY KEY (order_detail_id),
    CONSTRAINT uq_order_product UNIQUE (order_id, product_id),
    CONSTRAINT fk_detail_order   FOREIGN KEY (order_id)   REFERENCES Orders (order_id) ON DELETE CASCADE,
    CONSTRAINT fk_detail_product FOREIGN KEY (product_id) REFERENCES Products (product_id),
    CONSTRAINT chk_detail_qty      CHECK (quantity > 0),
    CONSTRAINT chk_detail_price    CHECK (unit_price > 0),
    CONSTRAINT chk_detail_discount CHECK (discount_pct BETWEEN 0 AND 100)
) ENGINE = InnoDB;

-- 8) Payments (one payment per order in this simplified model)
CREATE TABLE Payments (
    payment_id     INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    order_id       INT UNSIGNED  NOT NULL,
    payment_date   DATETIME      NOT NULL,
    payment_method VARCHAR(15)   NOT NULL,
    amount         DECIMAL(12,2) NOT NULL,
    payment_status VARCHAR(10)   NOT NULL,
    PRIMARY KEY (payment_id),
    CONSTRAINT uq_payment_order UNIQUE (order_id),
    CONSTRAINT fk_payment_order FOREIGN KEY (order_id) REFERENCES Orders (order_id) ON DELETE CASCADE,
    CONSTRAINT chk_payment_method CHECK (payment_method IN
        ('UPI','Credit Card','Debit Card','Cash','Net Banking','Wallet')),
    CONSTRAINT chk_payment_status CHECK (payment_status IN ('Completed','Failed','Refunded','Pending')),
    CONSTRAINT chk_payment_amount CHECK (amount >= 0)
) ENGINE = InnoDB;

-- 9) Inventory : current stock snapshot per store and product
CREATE TABLE Inventory (
    inventory_id      INT UNSIGNED NOT NULL AUTO_INCREMENT,
    store_id          INT UNSIGNED NOT NULL,
    product_id        INT UNSIGNED NOT NULL,
    quantity_on_hand  INT          NOT NULL,
    reorder_level     INT          NOT NULL,
    max_stock_level   INT          NOT NULL,
    last_restock_date DATE         NOT NULL,
    PRIMARY KEY (inventory_id),
    CONSTRAINT uq_inventory_store_product UNIQUE (store_id, product_id),
    CONSTRAINT fk_inventory_store   FOREIGN KEY (store_id)   REFERENCES Stores (store_id),
    CONSTRAINT fk_inventory_product FOREIGN KEY (product_id) REFERENCES Products (product_id),
    CONSTRAINT chk_inventory_qty     CHECK (quantity_on_hand >= 0),
    CONSTRAINT chk_inventory_reorder CHECK (reorder_level >= 0),
    CONSTRAINT chk_inventory_max     CHECK (max_stock_level >= reorder_level)
) ENGINE = InnoDB;

-- 10) Returns : a return is tied to one order line
CREATE TABLE Returns (
    return_id         INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    order_detail_id   INT UNSIGNED  NOT NULL,
    return_date       DATE          NOT NULL,
    quantity_returned SMALLINT UNSIGNED NOT NULL,
    return_reason     VARCHAR(30)   NOT NULL,
    refund_amount     DECIMAL(10,2) NOT NULL,
    return_status     VARCHAR(10)   NOT NULL DEFAULT 'Pending',
    PRIMARY KEY (return_id),
    CONSTRAINT fk_return_detail FOREIGN KEY (order_detail_id)
        REFERENCES Order_Details (order_detail_id) ON DELETE CASCADE,
    CONSTRAINT chk_return_qty    CHECK (quantity_returned > 0),
    CONSTRAINT chk_return_refund CHECK (refund_amount >= 0),
    CONSTRAINT chk_return_status CHECK (return_status IN ('Approved','Rejected','Pending')),
    CONSTRAINT chk_return_reason CHECK (return_reason IN
        ('Defective Product','Changed Mind','Not as Described','Wrong Item Delivered',
         'Damaged in Transit','Size/Fit Issue'))
) ENGINE = InnoDB;

SHOW TABLES;
