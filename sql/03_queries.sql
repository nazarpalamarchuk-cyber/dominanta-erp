-- ============================================================
-- ERP-система меблевого виробництва «DOMINANTA»
-- Файл: 03_queries.sql (SQL-запити до екранів Е1–Е9+)
-- ============================================================

USE dominanta_erp;
SET NAMES utf8mb4 COLLATE utf8mb4_unicode_ci;

-- ============================================================
-- Е1. ГОЛОВНА / ДАШБОРД (Dashboard — Директор, Менеджер, НВ, Комірник)
-- ============================================================

-- Q1.1 Оперативні зведення: лічильники замовлень за ключовими статусами
SELECT SUM(CASE WHEN o.status = 'В роботі' THEN 1 ELSE 0 END) AS 'Замовлення в роботі',
       SUM(CASE WHEN o.status = 'Готово до відправки' THEN 1 ELSE 0 END) AS 'Готово до відправки',
       SUM(CASE WHEN o.status = 'Нове' THEN 1 ELSE 0 END) AS 'Нові замовлення'
FROM orders AS o;

-- Q1.2 Сповіщення про недостачу сировини (залишок нижчий за мінімальний)
SELECT m.name AS 'Матеріал',
       CONCAT(m.stock_qty, ' ', m.unit) AS 'Поточний залишок',
       CONCAT(m.min_stock_qty, ' ', m.unit) AS 'Мінімальний залишок',
       CONCAT(m.min_stock_qty - m.stock_qty, ' ', m.unit) AS 'Дефіцит'
FROM materials AS m
WHERE m.stock_qty < m.min_stock_qty
ORDER BY (m.min_stock_qty - m.stock_qty) DESC;

-- Q1.3 Сповіщення про замовлення з найближчими або протермінованими дедлайнами
SELECT o.order_id AS '№ замовлення',
       c.name AS 'Клієнт',
       DATE_FORMAT(o.deadline, '%Y-%m-%d') AS 'Крайній термін',
       o.status AS 'Статус'
FROM orders AS o
JOIN clients AS c ON c.client_id = o.client_id
WHERE o.status IN ('Протерміноване', 'В роботі')
ORDER BY o.deadline ASC
LIMIT 5;

-- Q1.4 ТОП-5 товарів за кількістю замовлених одиниць
SELECT p.sku AS 'Артикул',
       p.name AS 'Товар',
       SUM(oi.quantity) AS 'Замовлено (шт.)',
       SUM(oi.quantity * oi.unit_price) AS 'На суму (грн)'
FROM products AS p
JOIN order_items AS oi ON oi.product_id = p.product_id
JOIN orders AS o ON o.order_id = oi.order_id
WHERE o.status <> 'Скасоване'
GROUP BY p.product_id, p.sku, p.name
HAVING SUM(oi.quantity) >= 1
ORDER BY SUM(oi.quantity) DESC, p.name ASC
LIMIT 5;

-- Q1.5 Зведені складські показники для ролі «Комірник» (скалярні підзапити)
SELECT (SELECT COUNT(m.material_id) FROM materials AS m) AS 'Позицій сировини',
       (SELECT COUNT(m.material_id) FROM materials AS m WHERE m.stock_qty < m.min_stock_qty) AS 'Критично мало сировини',
       (SELECT COUNT(p.product_id) FROM products  AS p WHERE p.stock_qty > 0) AS 'Товарів у наявності';

-- ============================================================
-- Е2. КАТАЛОГИ / СПИСКИ (Orders, Warehouse, Clients)
-- ============================================================

-- Q2.1 Каталог замовлень (JOIN 4 таблиць, LIKE, IN, BETWEEN, пагінація)
SET @ord_search_client = '%%';
SET @ord_date_from = '2026-08-01';
SET @ord_date_to = '2027-03-01';
SET @ord_limit = 5;
SET @ord_offset = 0;

PREPARE stmt_orders_catalog FROM '
  SELECT
    o.order_id AS `№`,
    GROUP_CONCAT(p.name ORDER BY p.name SEPARATOR '', '') AS `Товари`,
    c.name AS `Клієнт`,
    o.total_amount AS `Сума (грн)`,
    DATE_FORMAT(o.deadline, ''%Y-%m-%d'') AS `Дедлайн`,
    o.status AS `Статус`,
    o.payment_status AS `Оплата`
  FROM orders AS o
  JOIN clients AS c ON c.client_id = o.client_id
  JOIN order_items AS oi ON oi.order_id = o.order_id
  JOIN products AS p ON p.product_id = oi.product_id
  WHERE c.name LIKE ?
    AND o.deadline BETWEEN ? AND ?
    AND o.status IN (''Нове'', ''В роботі'', ''Готово до відправки'', ''Виконане'', ''Протерміноване'')
  GROUP BY o.order_id, c.name, o.total_amount, o.deadline, o.status, o.payment_status
  ORDER BY o.order_id ASC
  LIMIT ? OFFSET ?
';
EXECUTE stmt_orders_catalog USING @ord_search_client, @ord_date_from, @ord_date_to, @ord_limit, @ord_offset;
DEALLOCATE PREPARE stmt_orders_catalog;

-- Q2.2 Загальна кількість замовлень для пагінації
SELECT COUNT(o.order_id) AS 'Усього замовлень'
FROM orders AS o
JOIN clients AS c ON c.client_id = o.client_id
WHERE c.name LIKE @ord_search_client
  AND o.deadline BETWEEN @ord_date_from AND @ord_date_to
  AND o.status IN ('Нове', 'В роботі', 'Готово до відправки', 'Виконане', 'Протерміноване');
  
-- Q2.3 Каталог складу готової продукції (пошук за назвою/артикулом, діапазон цін, пагінація)
SET @prod_search = '%%';
SET @price_min = 1000.00;
SET @price_max = 10000.00;
SET @prod_limit = 5;
SET @prod_offset = 0;

PREPARE stmt_warehouse_catalog FROM '
  SELECT
    p.product_id AS `№`,
    p.sku AS `Артикул`,
    p.name AS `Найменування`,
    p.stock_qty AS `Кількість`,
    p.price AS `Ціна за одиницю (грн)`
  FROM products AS p
  WHERE (p.name LIKE ? OR p.sku LIKE ?)
    AND p.price BETWEEN ? AND ?
  ORDER BY p.product_id ASC
  LIMIT ? OFFSET ?
';
EXECUTE stmt_warehouse_catalog USING @prod_search, @prod_search, @price_min, @price_max, @prod_limit, @prod_offset;
DEALLOCATE PREPARE stmt_warehouse_catalog;

-- Q2.4 Пошук клієнтів без жодного замовлення (LEFT JOIN)
SELECT
  c.client_id AS '№',
  c.client_type AS 'Тип клієнта',
  c.name AS 'П.І.Б / Назва компанії',
  c.address AS 'Адреса',
  c.phone AS 'Номер телефону'
FROM clients AS c
LEFT JOIN orders AS o ON o.client_id = c.client_id
WHERE o.order_id IS NULL
ORDER BY c.client_id ASC;
  
-- ============================================================
-- Е3. КАРТКИ ЗАПИСІВ (Order Detail, Product Detail, Client Detail)
-- ============================================================

-- Q3.1 Картка замовлення: загальні дані, контакти клієнта та менеджер (JOIN 3 таблиць)
SET @order_id = 1;

SELECT
  o.order_id AS '№ замовлення',
  DATE_FORMAT(o.order_date, '%Y-%m-%d') AS 'Дата оформлення',
  DATE_FORMAT(o.deadline, '%Y-%m-%d') AS 'Дедлайн',
  o.status AS 'Статус',
  o.payment_status AS 'Статус оплати',
  o.total_amount AS 'Сума (грн)',
  c.name AS 'Клієнт',
  c.client_type AS 'Тип клієнта',
  c.phone AS 'Телефон клієнта',
  COALESCE(c.email, 'Не вказано') AS 'Email клієнта',
  c.address AS 'Адреса доставки',
  COALESCE(c.note, '—') AS 'Примітка',
  e.full_name AS 'Відповідальний менеджер'
FROM orders AS o
JOIN clients AS c ON c.client_id = o.client_id
JOIN employees AS e ON e.employee_id = o.employee_id
WHERE o.order_id = @order_id;

-- Q3.2 Картка замовлення: перелік товарних позицій у замовленні
SELECT
  p.sku AS 'Артикул',
  p.name AS 'Товар',
  oi.quantity AS 'Кількість (шт.)',
  oi.unit_price AS 'Ціна (грн)',
  (oi.quantity * oi.unit_price) AS 'Сума позиції (грн)'
FROM order_items AS oi
JOIN products AS p ON p.product_id = oi.product_id
WHERE oi.order_id = @order_id
ORDER BY p.name ASC;

-- Q3.3 Картка товару: повні характеристики виробу на складі
SET @product_id = 1;

SELECT
  p.product_id AS '№',
  p.sku AS 'Артикул',
  p.name AS 'Найменування',
  p.stock_qty AS 'Залишок (шт.)',
  p.price AS 'Ціна (грн)',
  p.package_dimensions AS 'Габарити в упаковці',
  COALESCE(p.sleeping_area, 'Не застосовується') AS 'Спальне місце',
  p.available_colors AS 'Доступні кольори',
  CASE WHEN p.has_drawer = 1 THEN 'Так' ELSE 'Ні' END AS 'Наявність шухляди'
FROM products AS p
WHERE p.product_id = @product_id;

-- Q3.4 Картка товару: технологічна карта витрат сировини на 1 одиницю виробу
SELECT
  m.name AS 'Матеріал',
  CONCAT(pm.qty_required, ' ', m.unit) AS 'Норма на 1 шт.',
  m.unit_price AS 'Ціна за од. (грн)',
  ROUND(pm.qty_required * m.unit_price, 2) AS 'Вартість у виробі (грн)',
  CONCAT(m.stock_qty, ' ', m.unit) AS 'Залишок на складі'
FROM product_materials AS pm
JOIN materials AS m ON m.material_id = pm.material_id
WHERE pm.product_id = @product_id
ORDER BY m.name ASC;

-- Q3.5 Картка клієнта: реквізити та зведена статистика його замовлень
SET @client_id = 1;

SELECT
  c.client_id AS '№',
  c.client_type AS 'Тип клієнта',
  c.name AS 'П.І.Б / Назва компанії',
  c.phone AS 'Телефон',
  COALESCE(c.email, 'Не вказано') AS 'Email',
  c.address AS 'Адреса',
  COALESCE(c.note, '—') AS 'Примітка',
  COUNT(o.order_id) AS 'Усього замовлень',
  COALESCE(
    SUM(CASE WHEN o.status <> 'Скасоване' THEN o.total_amount ELSE 0.00 END),
    0.00
  ) AS 'Сума замовлень (грн)',
  COALESCE(
    DATE_FORMAT(MAX(o.order_date), '%Y-%m-%d'),
    'Замовлень ще немає'
  ) AS 'Останнє замовлення'
FROM clients AS c
LEFT JOIN orders AS o ON o.client_id = c.client_id
WHERE c.client_id = @client_id
GROUP BY c.client_id;

-- ============================================================
-- Е4. ФОРМИ ДОДАВАННЯ (Довідники + INSERT із параметрами)
-- ============================================================

-- Q4.1 Оформлення нового замовлення з позиціями та перерахунком суми (транзакція)
SET @new_client_id = 1;
SET @new_manager_id = 1;

START TRANSACTION;

-- Крок 1: створюємо шапку замовлення (total_amount поки 0.00 за замовчуванням)
INSERT INTO orders (client_id, employee_id, order_date, deadline, status, payment_status)
VALUES (
  @new_client_id,
  @new_manager_id,
  CURRENT_DATE,
  DATE_ADD(CURRENT_DATE, INTERVAL 14 DAY),
  'Нове',
  'Не оплачено'
);

-- Крок 2: перехоплюємо ID, який MySQL щойно згенерував через AUTO_INCREMENT
SET @new_order_id = LAST_INSERT_ID();

-- Крок 3: додаємо 2 позиції, підтягуючи актуальну ціну прямо з products
INSERT INTO order_items (order_id, product_id, quantity, unit_price)
SELECT @new_order_id, p.product_id, 2, p.price
FROM products AS p
WHERE p.product_id = 1;

INSERT INTO order_items (order_id, product_id, quantity, unit_price)
SELECT @new_order_id, p.product_id, 1, p.price
FROM products AS p
WHERE p.product_id = 2;

-- Крок 4: рахуємо підсумкову суму замовлення на основі доданих позицій
UPDATE orders
SET total_amount = (
  SELECT COALESCE(SUM(quantity * unit_price), 0.00)
  FROM order_items
  WHERE order_id = @new_order_id
)
WHERE order_id = @new_order_id;

COMMIT;

-- Перевірка створеного замовлення
SELECT order_id, client_id, order_date, deadline, status, payment_status, total_amount
FROM orders
WHERE order_id = @new_order_id;

-- Q4.2 Оновлення статусу замовлення та фіксація передоплати (транзакція)
SET @upd_order_id = (SELECT MAX(order_id) FROM orders);
SET @prepay_amount = 3000.00;

START TRANSACTION;

-- Крок 1: переводимо замовлення в роботу й фіксуємо передоплату
UPDATE orders
SET status = 'В роботі',
    payment_status = 'Передоплата'
WHERE order_id = @upd_order_id
  AND status = 'Нове';

-- Крок 2: додаємо запис про надходження коштів у фінансовий журнал
INSERT INTO finance_transactions (tx_date, tx_type, category, amount, order_id)
VALUES (CURRENT_DATE, 'Дохід', 'Оплата замовлення', @prepay_amount, @upd_order_id);

COMMIT;

-- Перевірка результату одразу по двох таблицях
SELECT
  o.order_id AS '№ замовлення',
  o.status AS 'Статус',
  o.payment_status AS 'Статус оплати',
  o.total_amount AS 'Загальна сума (грн)',
  ft.amount AS 'Внесено (грн)',
  ft.category AS 'Категорія операції'
FROM orders AS o
JOIN finance_transactions AS ft ON ft.order_id = o.order_id
WHERE o.order_id = @upd_order_id;

-- Q4.3 Видача сировини в цех зі списанням залишку зі складу (транзакція)
SET @issue_material_id = 1;
SET @issue_qty = 2.00;
SET @issue_employee_id = 1;
SET @issue_order_id = (SELECT MAX(order_id) FROM orders);

START TRANSACTION;

-- Крок 1: списуємо кількість зі складу (страховка, щоб залишок не пішов у мінус)
UPDATE materials
SET stock_qty = stock_qty - @issue_qty
WHERE material_id = @issue_material_id
  AND stock_qty >= @issue_qty;

-- Крок 2: фіксуємо операцію в журналі видачі матеріалів
INSERT INTO material_issues (issue_date, material_id, quantity, employee_id, order_id)
VALUES (CURRENT_DATE, @issue_material_id, @issue_qty, @issue_employee_id, @issue_order_id);

COMMIT;

-- Перевірка: новий залишок матеріалу і створений запис видачі
SELECT
  m.name AS 'Матеріал',
  m.stock_qty AS 'Новий залишок',
  m.unit AS 'Од. вим.',
  mi.quantity AS 'Видано',
  mi.order_id AS 'Під замовлення №'
FROM material_issues AS mi
JOIN materials AS m ON m.material_id = mi.material_id
WHERE mi.issue_id = LAST_INSERT_ID();

-- ============================================================
-- Е5. СКАСУВАННЯ ТА ВИДАЛЕННЯ ЗАПИСІВ (Soft Delete / DELETE)
-- ============================================================

-- Q5.1 Скасування тестового замовлення (Soft Delete замість фізичного DELETE)
SET @cancel_order_id = (SELECT MAX(order_id) FROM orders);

UPDATE orders
SET status = 'Скасоване'
WHERE order_id = @cancel_order_id
  AND status NOT IN ('Виконане', 'Скасоване');

SELECT order_id, status, payment_status, total_amount
FROM orders
WHERE order_id = @cancel_order_id;


-- Q5.2 Безпечне видалення клієнта, який не має замовлень (DELETE + NOT EXISTS + ROLLBACK)
SET @del_client_id = (
  SELECT c.client_id
  FROM clients AS c
  LEFT JOIN orders AS o ON o.client_id = c.client_id
  WHERE o.order_id IS NULL
  LIMIT 1
);

START TRANSACTION;

DELETE FROM clients
WHERE client_id = @del_client_id
  AND NOT EXISTS (
    SELECT 1
    FROM orders AS o
    WHERE o.client_id = clients.client_id
  );

-- ROW_COUNT() показує, скільки рядків зачепив попередній DELETE (1 або 0)
SELECT ROW_COUNT() AS 'Видалено рядків', @del_client_id AS 'ID клієнта';

-- Відкочуємо транзакцію, щоб тестовий скрипт не псував базу при повторних запусках
ROLLBACK;

-- ============================================================
-- Е6. УПРАВЛІННЯ КАДРАМИ (Персонал, ролі та блокування доступу)
-- ============================================================

-- Q6.1 Штатний розпис: активні працівники, їхні ролі та кількість оформлених замовлень
SET @emp_only_active = 1;

SELECT
  e.employee_id AS '№',
  e.full_name AS 'П.І.Б.',
  e.position AS 'Посада',
  r.role_name AS 'Роль у системі',
  e.employment_type AS 'Тип зайнятості',
  e.salary AS 'Оклад (грн)',
  DATE_FORMAT(e.hire_date, '%Y-%m-%d') AS 'Дата прийняття',
  COUNT(o.order_id) AS 'Оформлено замовлень',
  CASE WHEN e.is_active = 1 THEN 'Активний' ELSE 'Заблокований' END AS 'Статус'
FROM employees AS e
JOIN roles AS r ON r.role_id = e.role_id
LEFT JOIN orders AS o ON o.employee_id = e.employee_id
WHERE e.is_active = @emp_only_active
GROUP BY e.employee_id, r.role_name
ORDER BY e.role_id ASC, e.full_name ASC;


-- Q6.2 М'яке блокування (деактивація) працівника при звільненні (транзакція з ROLLBACK)
SET @deactivate_emp_id = (
  SELECT MAX(employee_id)
  FROM employees
  WHERE is_active = 1
);

START TRANSACTION;

UPDATE employees
SET is_active = 0
WHERE employee_id = @deactivate_emp_id
  AND is_active = 1;

-- Перевіряємо, що статус змінився, а пов'язана історія не втрачена
SELECT
  e.employee_id AS '№',
  e.full_name AS 'П.І.Б.',
  e.position AS 'Посада',
  CASE WHEN e.is_active = 1 THEN 'Активний' ELSE 'Заблокований' END AS 'Новий статус',
  COUNT(o.order_id) AS 'Збережено замовлень в історії'
FROM employees AS e
LEFT JOIN orders AS o ON o.employee_id = e.employee_id
WHERE e.employee_id = @deactivate_emp_id
GROUP BY e.employee_id;

-- Відкочуємо тестову деактивацію, щоб усі працівники залишилися активними
ROLLBACK;

-- ============================================================
-- Е7. ФІНАНСОВА ЗВІТНІСТЬ ТА АНАЛІТИКА (Finance Dashboard)
-- ============================================================

-- Q7.1 Зведений фінансовий підсумок за період (доходи, витрати, чистий результат)
SET @fin_date_from = '2026-07-01';
SET @fin_date_to   = '2026-12-31';

SELECT
  COUNT(ft.transaction_id) AS 'Кількість операцій',
  COALESCE(SUM(CASE WHEN ft.tx_type = 'Дохід' THEN ft.amount ELSE 0.00 END), 0.00) AS 'Загальні доходи (грн)',
  COALESCE(SUM(CASE WHEN ft.tx_type = 'Витрата' THEN ft.amount ELSE 0.00 END), 0.00) AS 'Загальні витрати (грн)',
  COALESCE(SUM(
    CASE
      WHEN ft.tx_type = 'Дохід' THEN ft.amount
      ELSE -ft.amount
    END
  ), 0.00) AS 'Чистий результат (грн)'
FROM finance_transactions AS ft
WHERE ft.tx_date BETWEEN @fin_date_from AND @fin_date_to;


-- Q7.2 Журнал фінансових операцій із наростаючим балансом (віконна функція SUM OVER)
SELECT
  ft.transaction_id AS '№',
  DATE_FORMAT(ft.tx_date, '%Y-%m-%d') AS 'Дата',
  ft.tx_type AS 'Тип',
  ft.category AS 'Категорія',
  CASE
    WHEN ft.order_id IS NOT NULL THEN CONCAT('Замовлення №', ft.order_id)
    WHEN ft.receipt_id IS NOT NULL THEN CONCAT('Накладна ', mr.receipt_number)
    WHEN ft.employee_id IS NOT NULL THEN CONCAT('Працівник: ', e.full_name)
    ELSE 'Інша операція'
  END AS 'Документ-підстава',
  CASE
    WHEN ft.tx_type = 'Дохід' THEN ft.amount
    ELSE -ft.amount
  END AS 'Рух коштів (грн)',
  SUM(
    CASE
      WHEN ft.tx_type = 'Дохід' THEN ft.amount
      ELSE -ft.amount
    END
  ) OVER (ORDER BY ft.tx_date ASC, ft.transaction_id ASC) AS 'Наростаючий баланс (грн)'
FROM finance_transactions AS ft
LEFT JOIN material_receipts AS mr ON mr.receipt_id = ft.receipt_id
LEFT JOIN employees AS e ON e.employee_id = ft.employee_id
WHERE ft.tx_date BETWEEN @fin_date_from AND @fin_date_to
ORDER BY ft.tx_date ASC, ft.transaction_id ASC;

-- ============================================================
-- Е8. СКЛАДСЬКІ ТРАНЗАКЦІЇ ТА БЛОКУВАННЯ ЗАЛИШКІВ (FOR UPDATE)
-- ============================================================

-- Q8.1 Резервування готової продукції на складі з песимістичним блокуванням (FOR UPDATE)
SET @reserve_product_id = 1;
SET @reserve_qty = 1;

START TRANSACTION;

-- Крок 1: блокуємо рядок товару для інших сесій до завершення транзакції
SELECT product_id, name, stock_qty AS 'Залишок до резервування'
FROM products
WHERE product_id = @reserve_product_id
FOR UPDATE;

-- Крок 2: списуємо товар зі складу (із захистом від від'ємного залишку)
UPDATE products
SET stock_qty = stock_qty - @reserve_qty
WHERE product_id = @reserve_product_id
  AND stock_qty >= @reserve_qty;

-- Перевірка нового залишку всередині транзакції
SELECT
  product_id,
  name,
  stock_qty AS 'Залишок після резервування',
  ROW_COUNT() AS 'Статус операції'
FROM products
WHERE product_id = @reserve_product_id;

-- У реальному застосунку тут стоїть COMMIT; тут робимо ROLLBACK, щоб не псувати тестові залишки
ROLLBACK;


-- Q8.2 Оприбуткування прихідної накладної сировини (4 таблиці в одній транзакції)
SET @sup_id    = 1;
SET @rec_num   = 'ПН-2026-TEST';
SET @mat1_id   = 1;
SET @mat1_qty  = 10.00;
SET @mat1_cost = 450.00;
SET @mat2_id   = 2;
SET @mat2_qty  = 5.00;
SET @mat2_cost = 320.00;

START TRANSACTION;

-- Крок 1: створюємо шапку прихідної накладної
INSERT INTO material_receipts (receipt_number, supplier_id, receipt_date, total_amount)
VALUES (@rec_num, @sup_id, CURRENT_DATE, 0.00);

SET @new_receipt_id = LAST_INSERT_ID();

-- Крок 2: додаємо позиції сировини до накладної (пакетна вставка 2 рядків)
INSERT INTO material_receipt_items (receipt_id, material_id, quantity, unit_price)
VALUES
  (@new_receipt_id, @mat1_id, @mat1_qty, @mat1_cost),
  (@new_receipt_id, @mat2_id, @mat2_qty, @mat2_cost);

-- Крок 3: оновлюємо залишки сировини на складі
UPDATE materials
SET stock_qty = stock_qty + @mat1_qty
WHERE material_id = @mat1_id;

UPDATE materials
SET stock_qty = stock_qty + @mat2_qty
WHERE material_id = @mat2_id;

-- Крок 4: перераховуємо загальну суму накладної за її позиціями
UPDATE material_receipts
SET total_amount = (
  SELECT COALESCE(SUM(quantity * unit_price), 0.00)
  FROM material_receipt_items
  WHERE receipt_id = @new_receipt_id
)
WHERE receipt_id = @new_receipt_id;

-- Крок 5: фіксуємо витрату на закупівлю в журналі фінансів
INSERT INTO finance_transactions (tx_date, tx_type, category, amount, receipt_id)
SELECT CURRENT_DATE, 'Витрата', 'Закупівля сировини', mr.total_amount, mr.receipt_id
FROM material_receipts AS mr
WHERE mr.receipt_id = @new_receipt_id;

-- Перевірка результату всередині транзакції (накладна + постачальник + фінансова проводка)
SELECT
  mr.receipt_id AS 'ID накладної',
  mr.receipt_number AS 'Номер накладної',
  s.name AS 'Постачальник',
  mr.total_amount AS 'Сума накладної (грн)',
  ft.tx_type AS 'Тип фін. операції',
  ft.amount AS 'Списано в журналі (грн)'
FROM material_receipts AS mr
JOIN suppliers AS s ON s.supplier_id = mr.supplier_id
JOIN finance_transactions AS ft ON ft.receipt_id = mr.receipt_id
WHERE mr.receipt_id = @new_receipt_id;

-- Відкочуємо тестову накладну, щоб унікальний номер 'ПН-2026-TEST' не викликав конфлікт при повторному запуску
ROLLBACK;

-- ============================================================
-- Е9. АВТОРИЗАЦІЯ ТА КОНТРОЛЬ ДОСТУПУ (Login Screen)
-- ============================================================

-- Q9.1 Пошук облікового запису при вході в систему за логіном
SET @auth_login = 'manager';

SELECT
  e.employee_id AS 'ID',
  e.full_name AS 'П.І.Б.',
  e.position AS 'Посада',
  r.role_name AS 'Роль у системі',
  e.password_hash AS 'Хеш пароля'
FROM employees AS e
JOIN roles AS r ON r.role_id = e.role_id
WHERE e.login = @auth_login
  AND e.is_active = 1
  AND r.role_name <> 'Без доступу'
LIMIT 1;


-- Q9.2 Аудит доступу: хто з персоналу має право входу в ERP, а хто заблокований
SELECT
  e.employee_id AS '№',
  e.full_name AS 'П.І.Б.',
  COALESCE(e.login, '—') AS 'Логін',
  r.role_name AS 'Роль',
  CASE
    WHEN e.is_active = 0 THEN 'Заблоковано (звільнений)'
    WHEN r.role_name = 'Без доступу' OR e.login IS NULL THEN 'Доступ до ERP заборонено'
    ELSE 'Доступ дозволено'
  END AS 'Статус авторизації'
FROM employees AS e
JOIN roles AS r ON r.role_id = e.role_id
ORDER BY e.is_active DESC, r.role_id ASC, e.employee_id ASC;

