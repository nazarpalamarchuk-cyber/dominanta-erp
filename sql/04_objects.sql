-- ============================================================
-- 04_objects.sql — ОБ'ЄКТИ БД ТА РОЗМЕЖУВАННЯ ДОСТУПУ
-- DOMINANTA ERP (MySQL 8.0)
-- ============================================================

USE dominanta_erp;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;

-- ============================================================
-- БЛОК 1. ПРЕДСТАВЛЕННЯ (VIEWS)
-- ============================================================

-- V1. Зведений реєстр замовлень (спрощує JOIN 4 таблиць + підрахунок позицій)
CREATE OR REPLACE VIEW v_orders_summary AS
SELECT
  o.order_id,
  c.name AS client_name,
  c.client_type,
  e.full_name AS manager_name,
  o.order_date,
  o.deadline,
  o.status,
  o.payment_status,
  COALESCE(SUM(oi.quantity), 0) AS total_items,
  o.total_amount
FROM orders AS o
JOIN clients AS c ON c.client_id = o.client_id
JOIN employees AS e ON e.employee_id = o.employee_id
LEFT JOIN order_items AS oi ON oi.order_id = o.order_id
GROUP BY
  o.order_id, c.name, c.client_type, e.full_name,
  o.order_date, o.deadline, o.status, o.payment_status, o.total_amount;

-- V2. Критичні залишки сировини (для комірника та закупівель)
CREATE OR REPLACE VIEW v_low_stock_materials AS
SELECT
  m.material_id,
  m.name AS material_name,
  m.unit,
  m.stock_qty,
  m.min_stock_qty,
  ROUND(m.min_stock_qty - m.stock_qty, 2) AS deficit_qty,
  ROUND((m.min_stock_qty - m.stock_qty) * m.unit_price, 2) AS restock_est_cost
FROM materials AS m
WHERE m.stock_qty <= m.min_stock_qty;

-- V3. Публічний довідник активних працівників (приховує salary, login і password_hash)
CREATE OR REPLACE VIEW v_employees_public AS
SELECT
  e.employee_id,
  e.full_name,
  e.position,
  r.role_name,
  e.phone,
  COALESCE(e.email, 'Не вказано') AS email,
  e.employment_type
FROM employees AS e
JOIN roles AS r ON r.role_id = e.role_id
WHERE e.is_active = 1;

-- ============================================================
-- БЛОК 2. ТРИГЕРИ (TRIGGERS)
-- ============================================================

DROP TRIGGER IF EXISTS trg_material_issues_before_insert;
DROP TRIGGER IF EXISTS trg_order_items_after_insert;

DELIMITER $$

-- T1. Охоронець складу: забороняє видачу сировини, якщо на складі її менше, ніж потрібно
CREATE TRIGGER trg_material_issues_before_insert
BEFORE INSERT ON material_issues
FOR EACH ROW
BEGIN
  DECLARE v_current_stock DECIMAL(10, 2);

  SELECT stock_qty INTO v_current_stock
  FROM materials
  WHERE material_id = NEW.material_id;

  IF v_current_stock < NEW.quantity THEN
    SIGNAL SQLSTATE '45000'
      SET MESSAGE_TEXT = 'Помилка: недостатньо сировини на складі для видачі';
  END IF;
END$$

-- T2. Автоматичний перерахунок суми замовлення після додавання нової позиції
CREATE TRIGGER trg_order_items_after_insert
AFTER INSERT ON order_items
FOR EACH ROW
BEGIN
  UPDATE orders
  SET total_amount = (
    SELECT COALESCE(SUM(quantity * unit_price), 0.00)
    FROM order_items
    WHERE order_id = NEW.order_id
  )
  WHERE order_id = NEW.order_id;
END$$

DELIMITER ;

-- ============================================================
-- БЛОК 3. ДОДАТКОВІ ІНДЕКСИ ОПТИМІЗАЦІЇ (INDEXES)
-- ============================================================

-- I1. Швидкий пошук і сортування клієнтів за П.І.Б. / назвою компанії
CREATE INDEX idx_clients_name
  ON clients (name);

-- I2. Швидкий пошук і сортування товарів на складі за найменуванням
CREATE INDEX idx_products_name
  ON products (name);

-- I3. Складений індекс для фільтрації активних працівників та сортування за роллю (Q6.1, V3)
CREATE INDEX idx_employees_active_role
  ON employees (is_active, role_id);
  
-- ============================================================
-- БЛОК 4. РОЛЬОВА МОДЕЛЬ ДОСТУПУ (RBAC: ROLES, GRANTS, USERS)
-- ============================================================

-- Крок 1: створюємо 4 ролі за матрицею доступу
CREATE ROLE IF NOT EXISTS
  'role_director',
  'role_manager',
  'role_prod_chief',
  'role_storekeeper';

-- Крок 2: роздаємо права ролям за принципом найменших привілеїв

-- 2.1 Директор: повний доступ до всієї бази
GRANT ALL PRIVILEGES ON dominanta_erp.* TO 'role_director';

-- 2.2 Менеджер: клієнти, замовлення, перегляд складу, фіксація оплат (без доступу до employees)
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.clients TO 'role_manager';
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.orders TO 'role_manager';
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.order_items TO 'role_manager';
GRANT SELECT ON dominanta_erp.products TO 'role_manager';
GRANT SELECT, INSERT ON dominanta_erp.finance_transactions TO 'role_manager';
GRANT SELECT ON dominanta_erp.v_orders_summary TO 'role_manager';
GRANT SELECT ON dominanta_erp.v_employees_public TO 'role_manager';

-- 2.3 Начальник виробництва: зміна лише статусу замовлень, техкарти, сировина і видача (без фінансів)
GRANT SELECT, UPDATE (status) ON dominanta_erp.orders TO 'role_prod_chief';
GRANT SELECT ON dominanta_erp.order_items TO 'role_prod_chief';
GRANT SELECT, UPDATE ON dominanta_erp.products TO 'role_prod_chief';
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.product_materials TO 'role_prod_chief';
GRANT SELECT, UPDATE ON dominanta_erp.materials TO 'role_prod_chief';
GRANT SELECT, INSERT ON dominanta_erp.material_issues TO 'role_prod_chief';
GRANT SELECT ON dominanta_erp.v_orders_summary TO 'role_prod_chief';
GRANT SELECT ON dominanta_erp.v_low_stock_materials TO 'role_prod_chief';
GRANT SELECT ON dominanta_erp.v_employees_public TO 'role_prod_chief';

-- 2.4 Комірник: склад готової продукції, сировина, постачальники, накладні та видача
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.products TO 'role_storekeeper';
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.materials TO 'role_storekeeper';
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.suppliers TO 'role_storekeeper';
GRANT SELECT, INSERT, UPDATE ON dominanta_erp.material_receipts TO 'role_storekeeper';
GRANT SELECT, INSERT ON dominanta_erp.material_receipt_items TO 'role_storekeeper';
GRANT SELECT, INSERT ON dominanta_erp.material_issues TO 'role_storekeeper';
GRANT SELECT ON dominanta_erp.v_low_stock_materials TO 'role_storekeeper';
GRANT SELECT ON dominanta_erp.v_employees_public TO 'role_storekeeper';

-- Крок 3: створюємо облікові записи БД для кожної ролі
CREATE USER IF NOT EXISTS 'erp_director'@'localhost' IDENTIFIED BY 'Dir_Pass_2026!';
CREATE USER IF NOT EXISTS 'erp_manager'@'localhost' IDENTIFIED BY 'Mgr_Pass_2026!';
CREATE USER IF NOT EXISTS 'erp_prod_chief'@'localhost' IDENTIFIED BY 'Prod_Pass_2026!';
CREATE USER IF NOT EXISTS 'erp_storekeeper'@'localhost' IDENTIFIED BY 'Store_Pass_2026!';

-- Крок 4: прив'язуємо ролі до користувачів і вмикаємо їх за замовчуванням при вході
GRANT 'role_director' TO 'erp_director'@'localhost';
GRANT 'role_manager' TO 'erp_manager'@'localhost';
GRANT 'role_prod_chief' TO 'erp_prod_chief'@'localhost';
GRANT 'role_storekeeper' TO 'erp_storekeeper'@'localhost';

SET DEFAULT ROLE 'role_director' TO 'erp_director'@'localhost';
SET DEFAULT ROLE 'role_manager' TO 'erp_manager'@'localhost';
SET DEFAULT ROLE 'role_prod_chief' TO 'erp_prod_chief'@'localhost';
SET DEFAULT ROLE 'role_storekeeper' TO 'erp_storekeeper'@'localhost';

FLUSH PRIVILEGES;