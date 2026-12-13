-- =====================================================================
-- NOMI seed: reference data + 1,000,000 ORDERS using generate_series()
--
-- Only the orders table is bulk-generated. Every other table stays small:
--   order_items / order_item_addons / payments / cash_reports are created only for
--   the most recent :detail_days days of orders (default 7), so the app and the
--   reports have real lines and payments to show. Older orders carry just their
--   total (a realistic amount); their lines are not generated.
--
-- WARNING: this EMPTIES every NOMI table first, then reloads it.
-- Run with psql as a superuser, after nomi_schema_updated.sql:
--     psql -U postgres -d nomi -f database/nomi_seed.sql
-- Options:
--     -v orders=20000        smaller data set (default 1000000)
--     -v detail_days=30      keep lines/payments for the last 30 days (default 7)
--
-- Demo logins:  owner1   / Owner#1234     cashier1 / Cashier#1234
--               cashier2 / Cashier#1234   kitchen1 / Kitchen#1234
-- =====================================================================
\set ON_ERROR_STOP on
\timing on
\if :{?orders}
\else
  \set orders 1000000
\endif
\if :{?detail_days}
\else
  \set detail_days 7
\endif

BEGIN;   -- all or nothing: an error leaves the database as it was

TRUNCATE audit_logs, cash_reports, inventory_logs, payments, order_item_addons, order_items,
         orders, expenses, recipes, addons, discounts, ingredients, menu_items, categories, users
         RESTART IDENTITY CASCADE;

-- Bulk load: skip triggers (audit/totals/stock/notify) for speed. Totals are computed
-- with set-based SQL below, so the data stays consistent.
SET LOCAL session_replication_role = replica;
SET LOCAL TIME ZONE 'Asia/Manila';

-- ---------- reference data (small) ----------------------------------------
INSERT INTO users (full_name, username, password_hash, role) VALUES
 ('Maria Santos', 'owner1',   crypt('Owner#1234',   gen_salt('bf')), 'owner'),     -- id 1
 ('Carla Reyes',  'cashier1', crypt('Cashier#1234', gen_salt('bf')), 'cashier'),   -- id 2
 ('Dan Cruz',     'cashier2', crypt('Cashier#1234', gen_salt('bf')), 'cashier'),   -- id 3
 ('Ken Dizon',    'kitchen1', crypt('Kitchen#1234', gen_salt('bf')), 'kitchen');   -- id 4

INSERT INTO categories (category_name) VALUES ('Coffee'), ('Non-Coffee'), ('Pastries'), ('Meals');

INSERT INTO menu_items (category_id, item_name, price) VALUES
 (1,'Espresso',90), (1,'Americano',110), (1,'Cafe Latte',130), (1,'Cappuccino',130),
 (1,'Spanish Latte',150), (1,'Caramel Macchiato',160),
 (2,'Matcha Latte',150), (2,'Hot Chocolate',130), (2,'Iced Tea',90),
 (3,'Croissant',95), (3,'Blueberry Muffin',85), (3,'Cheesecake Slice',140),
 (4,'Chicken Sandwich',180), (4,'Tuna Pasta',210), (4,'Beef Rice Bowl',230);

INSERT INTO ingredients (ingredient_name, unit, stock_qty, reorder_level, cost_per_unit) VALUES
 ('Espresso beans','g',8000,1000,0.8000), ('Fresh milk','ml',30000,4000,0.0800),
 ('Oat milk','ml',8000,1500,0.2000),      ('Sugar syrup','ml',6000,800,0.0600),
 ('Caramel sauce','ml',4000,500,0.1200),  ('Matcha powder','g',1500,200,2.5000),
 ('Chocolate powder','g',3000,400,0.4000),('Tea concentrate','ml',10000,1500,0.0400),
 ('Croissant (ready)','pcs',120,30,28.0000), ('Muffin (ready)','pcs',100,25,22.0000),
 ('Cheesecake slice (ready)','pcs',60,15,45.0000), ('Chicken fillet','g',9000,1500,0.3500),
 ('Bread','pcs',150,40,6.0000), ('Pasta','g',8000,1200,0.1000),
 ('Tuna','g',4000,600,0.3000), ('Beef strips','g',8000,1200,0.5000), ('Rice','g',25000,3000,0.0400);

INSERT INTO recipes (item_id, ingredient_id, qty_used)
SELECT m.item_id, i.ingredient_id, v.q
FROM (VALUES
 ('Espresso','Espresso beans',18), ('Americano','Espresso beans',18),
 ('Cafe Latte','Espresso beans',18), ('Cafe Latte','Fresh milk',200),
 ('Cappuccino','Espresso beans',18), ('Cappuccino','Fresh milk',150),
 ('Spanish Latte','Espresso beans',18), ('Spanish Latte','Fresh milk',180), ('Spanish Latte','Sugar syrup',20),
 ('Caramel Macchiato','Espresso beans',18), ('Caramel Macchiato','Fresh milk',180), ('Caramel Macchiato','Caramel sauce',20),
 ('Matcha Latte','Matcha powder',8), ('Matcha Latte','Fresh milk',200),
 ('Hot Chocolate','Chocolate powder',30), ('Hot Chocolate','Fresh milk',220),
 ('Iced Tea','Tea concentrate',120), ('Iced Tea','Sugar syrup',20),
 ('Croissant','Croissant (ready)',1), ('Blueberry Muffin','Muffin (ready)',1),
 ('Cheesecake Slice','Cheesecake slice (ready)',1),
 ('Chicken Sandwich','Chicken fillet',120), ('Chicken Sandwich','Bread',2),
 ('Tuna Pasta','Pasta',150), ('Tuna Pasta','Tuna',60),
 ('Beef Rice Bowl','Beef strips',120), ('Beef Rice Bowl','Rice',200)
) AS v(item, ing, q)
JOIN menu_items m ON m.item_name = v.item
JOIN ingredients i ON i.ingredient_name = v.ing;

INSERT INTO addons (category_id, addon_name, price, ingredient_id, qty_used) VALUES
 (1,'Extra shot',30,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Espresso beans'),18),
 (1,'Oat milk',40,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Oat milk'),150),
 (1,'Vanilla syrup',25,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Sugar syrup'),15),
 (1,'Whipped cream',25,NULL,0),
 (2,'Oat milk',40,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Oat milk'),150),
 (2,'Whipped cream',25,NULL,0),
 (3,'Warm up',0,NULL,0),
 (4,'Extra rice',30,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Rice'),100),
 (4,'Extra sauce',15,NULL,0);

INSERT INTO discounts (discount_name, discount_type, discount_value, created_by) VALUES
 ('Merienda Combo','percent',10,1),        -- id 1
 ('Rainy Day Special','fixed',20,1);       -- id 2

-- add-on lookup used to generate consistent add-on lines (about 30% of lines get one)
CREATE TEMP TABLE tmp_addon_map ON COMMIT DROP AS
SELECT category_id, addon_id, price,
       (row_number() OVER (PARTITION BY category_id ORDER BY addon_id) - 1) AS idx,
       count(*) OVER (PARTITION BY category_id) AS cnt
FROM addons;

-- ---------- 1) ORDERS: the 1,000,000-row table ----------------------------
-- 730 days, 07:00-21:00, oldest first. ~5% discounted, ~2% voided.
-- Each order already carries a realistic total (P90 to about P650); for the most
-- recent :detail_days days the total is recalculated from the real lines in step 4.
INSERT INTO orders (order_id, client_uuid, order_no, user_id, discount_id, order_type, status,
                    voided_by_user_id, void_reason, voided_at, discount_amount, total_amount, created_at)
SELECT g, gen_random_uuid(),
       to_char(ts, 'YYMMDD') || '-' || lpad(g::TEXT, 7, '0'),
       cashier, did, otype,
       CASE WHEN voided THEN 'voided' ELSE 'completed' END,
       CASE WHEN voided THEN cashier END,
       CASE WHEN voided THEN (ARRAY['Customer changed mind','Wrong item entered','Duplicate order','Customer left'])[1 + g % 4] END,
       CASE WHEN voided THEN ts + interval '5 minutes' END,
       disc, sub - disc, ts
FROM (
    SELECT q.*, CASE WHEN did IS NULL THEN 0 ELSE fn_discount_amount(did, sub) END AS disc
    FROM (
        SELECT g,
               CASE WHEN g % 2 = 0 THEN 2 ELSE 3 END                        AS cashier,
               CASE WHEN r3 < 0.05 THEN 1 + (g / 2) % 2 END                 AS did,
               CASE WHEN r1 < 0.55 THEN 'dine_in' ELSE 'takeout' END        AS otype,
               (r2 < 0.02)                                                  AS voided,
               (((current_date - 730 + ((g - 1)::BIGINT * 730 / :orders)::INT) + time '07:00')
                  + random() * interval '14 hours')::timestamptz            AS ts,
               (90 + floor(random() * 45) * 10
                   + CASE WHEN random() < 0.4 THEN 90 + floor(random() * 14) * 10 ELSE 0 END)::NUMERIC(10,2) AS sub
        FROM (SELECT g, random() AS r1, random() AS r2, random() AS r3
              FROM generate_series(1, :orders) g) x
    ) q
) y;

-- ---------- 2) order lines: recent orders only ----------------------------
INSERT INTO order_items (order_item_id, order_id, item_id, quantity, unit_price, customization, line_total)
SELECT (o.order_id - 1) * 3 + n, o.order_id, m.item_id,
       1 + ((o.order_id + n) % 3),
       m.price,
       CASE WHEN (o.order_id + n) % 17 = 0 THEN 'less sugar' WHEN (o.order_id + n) % 23 = 0 THEN 'no ice' END,
       (1 + ((o.order_id + n) % 3)) * (m.price + COALESCE(ad.price, 0))
FROM orders o
CROSS JOIN LATERAL generate_series(1, 1 + (o.order_id % 3)) AS n
JOIN menu_items m ON m.item_id = 1 + ((o.order_id * 7 + n * 13) % 15)
LEFT JOIN tmp_addon_map ad
       ON ad.category_id = m.category_id
      AND ad.idx = (o.order_id + n) % ad.cnt
      AND (o.order_id + n) % 10 < 3
WHERE o.created_at >= current_date - :detail_days;

-- ---------- 3) add-ons (same rule as above, so line totals match) ---------
INSERT INTO order_item_addons (order_item_id, addon_id, quantity, unit_price)
SELECT oi.order_item_id, ad.addon_id, 1, ad.price
FROM order_items oi
JOIN menu_items m ON m.item_id = oi.item_id
JOIN tmp_addon_map ad
  ON ad.category_id = m.category_id
 AND ad.idx = (oi.order_id + (oi.order_item_id - (oi.order_id - 1) * 3)) % ad.cnt
WHERE (oi.order_id + (oi.order_item_id - (oi.order_id - 1) * 3)) % 10 < 3;

-- ---------- 4) recent orders: discount and total from their real lines ----
UPDATE orders o
   SET discount_amount = d.disc, total_amount = d.sub - d.disc
  FROM (SELECT s.order_id, s.sub,
               CASE WHEN oo.discount_id IS NULL THEN 0 ELSE fn_discount_amount(oo.discount_id, s.sub) END AS disc
          FROM (SELECT order_id, SUM(line_total) AS sub FROM order_items GROUP BY order_id) s
          JOIN orders oo ON oo.order_id = s.order_id) d
 WHERE d.order_id = o.order_id;

-- ---------- 5) payments: recent orders only (voided = refunded) -----------
INSERT INTO payments (order_id, method, amount_paid, change_given, status, provider_ref, paid_at)
SELECT p.order_id, p.method,
       CASE WHEN p.method = 'cash' THEN ceil(p.total_amount / 50.0) * 50 ELSE p.total_amount END,
       CASE WHEN p.method = 'cash' THEN ceil(p.total_amount / 50.0) * 50 - p.total_amount ELSE 0 END,
       CASE WHEN p.status = 'voided' THEN 'refunded' ELSE 'paid' END,
       CASE WHEN p.method <> 'cash' THEN 'REF' || lpad(p.order_id::TEXT, 9, '0') END,
       p.created_at + interval '2 minutes'
FROM (
    SELECT order_id, total_amount, created_at, status,
           CASE WHEN order_id % 100 < 48 THEN 'cash'
                WHEN order_id % 100 < 85 THEN 'ewallet'
                ELSE 'card' END AS method
    FROM orders WHERE created_at >= current_date - :detail_days
) p;

-- ---------- 6) stock-ins, expenses, cash reports (all small) --------------
INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, unit_cost, created_at)
SELECT i.ingredient_id, 1, 'stock_in', 50 + (g % 10) * 50, i.cost_per_unit,
       now() - (g % 730) * interval '1 day'
FROM generate_series(1, 3000) g
JOIN ingredients i ON i.ingredient_id = 1 + (g % 17);

INSERT INTO expenses (user_id, category, description, amount, expense_date)
SELECT 1, c.cat, c.cat || ' - ' || to_char(d, 'Mon YYYY'), c.amt, d::date
FROM generate_series(date_trunc('month', current_date) - interval '23 months',
                     date_trunc('month', current_date), interval '1 month') d
CROSS JOIN (VALUES ('Rent', 18000.00), ('Utilities', 6500.00), ('Wages', 42000.00),
                   ('Supplies', 5200.00), ('Marketing', 2500.00)) AS c(cat, amt)
WHERE d::date <= current_date;

-- end-of-day cash reports for the days that have payments (counted cash sometimes a little off)
INSERT INTO cash_reports (user_id, report_date, expected_cash, actual_cash, created_at)
SELECT cs.u, d::date, x.e, GREATEST(x.e + (ARRAY[0, 0, 0, -20, -50, 10])[1 + floor(random() * 6)::INT], 0),
       (d::date + time '21:30')::timestamptz
FROM generate_series(current_date - :detail_days, current_date - 1, interval '1 day') d
CROSS JOIN (VALUES (2), (3)) AS cs(u)
CROSS JOIN LATERAL (SELECT fn_cash_expected(cs.u, d::date) AS e) x;

-- make two ingredients low so the low-stock alert has something to show
UPDATE ingredients SET stock_qty = reorder_level - 100 WHERE ingredient_name = 'Oat milk';
UPDATE ingredients SET stock_qty = reorder_level - 2   WHERE ingredient_name = 'Croissant (ready)';

-- ---------- finish --------------------------------------------------------
SELECT setval(pg_get_serial_sequence('orders','order_id'),           (SELECT max(order_id) FROM orders));
SELECT setval(pg_get_serial_sequence('order_items','order_item_id'), (SELECT max(order_item_id) FROM order_items));

COMMIT;

VACUUM ANALYZE;

SELECT 'orders' AS table_name, count(*) AS rows FROM orders
UNION ALL SELECT 'order_items', count(*) FROM order_items
UNION ALL SELECT 'order_item_addons', count(*) FROM order_item_addons
UNION ALL SELECT 'payments', count(*) FROM payments
UNION ALL SELECT 'cash_reports', count(*) FROM cash_reports
UNION ALL SELECT 'inventory_logs', count(*) FROM inventory_logs
UNION ALL SELECT 'expenses', count(*) FROM expenses;