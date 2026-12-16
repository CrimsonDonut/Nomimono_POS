--
-- PostgreSQL database dump
--

\restrict 4XaV1HKsZa1UoXiGIejcj7hkVfiXAQAmi0FyuH2Utzsf2EblpHl29EbvK7oq0sz

-- Dumped from database version 18.7
-- Dumped by pg_dump version 19.0

-- Started on 2026-12-16 15:16:34

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET transaction_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- TOC entry 2 (class 3079 OID 17024)
-- Name: pgcrypto; Type: EXTENSION; Schema: -; Owner: -
--

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA public;


--
-- TOC entry 5392 (class 0 OID 0)
-- Dependencies: 2
-- Name: EXTENSION pgcrypto; Type: COMMENT; Schema: -; Owner: 
--

COMMENT ON EXTENSION pgcrypto IS 'cryptographic functions';


--
-- TOC entry 342 (class 1255 OID 17487)
-- Name: fn_addon_sales(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_addon_sales(p_from date, p_to date) RETURNS TABLE(addon_name character varying, times_ordered bigint, addon_revenue numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT a.addon_name, SUM(x.quantity * oi.quantity), SUM(x.unit_price * x.quantity * oi.quantity)
    FROM orders o
    JOIN order_items oi      ON oi.order_id = o.order_id
    JOIN order_item_addons x ON x.order_item_id = oi.order_item_id
    JOIN addons a            ON a.addon_id = x.addon_id
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY a.addon_name
    ORDER BY 3 DESC;
$$;


ALTER FUNCTION public.fn_addon_sales(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 300 (class 1255 OID 17438)
-- Name: fn_assert_role(integer, text[]); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_assert_role(p_user_id integer, p_roles text[]) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_role VARCHAR;
BEGIN
    SELECT u.role INTO v_role FROM users u WHERE u.user_id = p_user_id AND u.is_active;
    IF v_role IS NULL THEN
        RAISE EXCEPTION 'User % not found or inactive', p_user_id USING ERRCODE = '28000';
    END IF;
    IF NOT (v_role = ANY (p_roles)) THEN
        RAISE EXCEPTION 'Role "%" is not allowed to do this', v_role USING ERRCODE = '42501';
    END IF;
    PERFORM set_config('nomi.user_id', p_user_id::TEXT, true);
END $$;


ALTER FUNCTION public.fn_assert_role(p_user_id integer, p_roles text[]) OWNER TO postgres;

--
-- TOC entry 253 (class 1255 OID 17495)
-- Name: fn_audit_report(date, date, character varying, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_audit_report(p_from date, p_to date, p_table character varying DEFAULT NULL::character varying, p_limit integer DEFAULT 100) RETURNS TABLE(audit_id bigint, changed_at timestamp with time zone, table_name character varying, record_id character varying, action character varying, changed_by integer, db_user text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT a.audit_id, a.changed_at, a.table_name, a.record_id, a.action, a.changed_by, a.db_user
    FROM audit_logs a
    WHERE a.changed_at >= p_from AND a.changed_at < p_to + 1
      AND (p_table IS NULL OR a.table_name = p_table)
    ORDER BY a.changed_at DESC
    LIMIT p_limit;
$$;


ALTER FUNCTION public.fn_audit_report(p_from date, p_to date, p_table character varying, p_limit integer) OWNER TO postgres;

--
-- TOC entry 289 (class 1255 OID 17486)
-- Name: fn_best_sellers(date, date, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_best_sellers(p_from date, p_to date, p_limit integer DEFAULT 10) RETURNS TABLE(item_name character varying, units_sold bigint, revenue numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT m.item_name, SUM(oi.quantity), SUM(oi.line_total)
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN menu_items m   ON m.item_id = oi.item_id
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY m.item_name
    ORDER BY 2 DESC
    LIMIT p_limit;
$$;


ALTER FUNCTION public.fn_best_sellers(p_from date, p_to date, p_limit integer) OWNER TO postgres;

--
-- TOC entry 320 (class 1255 OID 17476)
-- Name: fn_calculate_order_total(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_calculate_order_total(p_order_id integer) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT s.sub - fn_discount_amount((SELECT o.discount_id FROM orders o WHERE o.order_id = p_order_id), s.sub)
    FROM (SELECT COALESCE(SUM(oi.quantity * (oi.unit_price + COALESCE(
              (SELECT SUM(a.unit_price * a.quantity) FROM order_item_addons a
                WHERE a.order_item_id = oi.order_item_id), 0))), 0) AS sub
          FROM order_items oi WHERE oi.order_id = p_order_id) s;
$$;


ALTER FUNCTION public.fn_calculate_order_total(p_order_id integer) OWNER TO postgres;

--
-- TOC entry 355 (class 1255 OID 17493)
-- Name: fn_cash_expected(integer, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_cash_expected(p_user_id integer, p_date date) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT COALESCE(SUM(p.amount_paid - p.change_given), 0)
    FROM orders o JOIN payments p ON p.order_id = o.order_id
    WHERE o.user_id = p_user_id AND o.created_at >= p_date AND o.created_at < p_date + 1
      AND o.status <> 'voided' AND p.method = 'cash' AND p.status = 'paid';
$$;


ALTER FUNCTION public.fn_cash_expected(p_user_id integer, p_date date) OWNER TO postgres;

--
-- TOC entry 359 (class 1255 OID 17494)
-- Name: fn_cash_reports(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_cash_reports(p_from date, p_to date) RETURNS TABLE(report_id integer, report_date date, cashier character varying, expected_cash numeric, actual_cash numeric, variance numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT c.report_id, c.report_date, u.full_name, c.expected_cash, c.actual_cash,
           c.actual_cash - c.expected_cash
    FROM cash_reports c JOIN users u ON u.user_id = c.user_id
    WHERE c.report_date BETWEEN p_from AND p_to
    ORDER BY c.report_date DESC, u.full_name;
$$;


ALTER FUNCTION public.fn_cash_reports(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 334 (class 1255 OID 17436)
-- Name: fn_discount_amount(integer, numeric); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_discount_amount(p_discount_id integer, p_subtotal numeric) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT COALESCE((
        SELECT LEAST(p_subtotal,
                     CASE d.discount_type WHEN 'percent' THEN ROUND(p_subtotal * d.discount_value / 100, 2)
                                          ELSE d.discount_value END)
        FROM discounts d WHERE d.discount_id = p_discount_id), 0);
$$;


ALTER FUNCTION public.fn_discount_amount(p_discount_id integer, p_subtotal numeric) OWNER TO postgres;

--
-- TOC entry 367 (class 1255 OID 17473)
-- Name: fn_get_addons(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_get_addons(p_item_id integer) RETURNS TABLE(addon_id integer, addon_name character varying, price numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT a.addon_id, a.addon_name, a.price
    FROM menu_items m JOIN addons a ON a.category_id = m.category_id
    WHERE m.item_id = p_item_id AND a.is_available
    ORDER BY a.addon_name;
$$;


ALTER FUNCTION public.fn_get_addons(p_item_id integer) OWNER TO postgres;

--
-- TOC entry 263 (class 1255 OID 17474)
-- Name: fn_get_discounts(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_get_discounts() RETURNS TABLE(discount_id integer, discount_name character varying, discount_type character varying, discount_value numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT d.discount_id, d.discount_name, d.discount_type, d.discount_value
    FROM discounts d WHERE d.is_active ORDER BY d.discount_name;
$$;


ALTER FUNCTION public.fn_get_discounts() OWNER TO postgres;

--
-- TOC entry 319 (class 1255 OID 17471)
-- Name: fn_get_menu(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_get_menu(p_category_id integer DEFAULT NULL::integer) RETURNS TABLE(item_id integer, item_name character varying, category_name character varying, price numeric, is_available boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT m.item_id, m.item_name, c.category_name, m.price, m.is_available
    FROM menu_items m JOIN categories c ON c.category_id = m.category_id
    WHERE p_category_id IS NULL OR m.category_id = p_category_id
    ORDER BY c.category_name, m.item_name;
$$;


ALTER FUNCTION public.fn_get_menu(p_category_id integer) OWNER TO postgres;

--
-- TOC entry 291 (class 1255 OID 17491)
-- Name: fn_item_cost(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_item_cost() RETURNS TABLE(item_name character varying, price numeric, food_cost numeric, gross_margin numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT m.item_name, m.price, SUM(r.qty_used * i.cost_per_unit),
           m.price - SUM(r.qty_used * i.cost_per_unit)
    FROM menu_items m
    JOIN recipes r     ON r.item_id = m.item_id
    JOIN ingredients i ON i.ingredient_id = r.ingredient_id
    GROUP BY m.item_id, m.item_name, m.price
    ORDER BY m.item_name;
$$;


ALTER FUNCTION public.fn_item_cost() OWNER TO postgres;

--
-- TOC entry 273 (class 1255 OID 17479)
-- Name: fn_kitchen_queue(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_kitchen_queue() RETURNS TABLE(order_id integer, order_no character varying, order_type character varying, status character varying, created_at timestamp with time zone, items text)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.order_id, o.order_no, o.order_type, o.status, o.created_at,
           (SELECT string_agg(oi.quantity || 'x ' || m.item_name
                   || COALESCE(' + ' || (SELECT string_agg(a.addon_name ||
                          CASE WHEN x.quantity > 1 THEN ' x' || x.quantity ELSE '' END, ', ')
                        FROM order_item_addons x JOIN addons a USING (addon_id)
                        WHERE x.order_item_id = oi.order_item_id), '')
                   || COALESCE(' (' || oi.customization || ')', ''), '; ' ORDER BY oi.order_item_id)
              FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
             WHERE oi.order_id = o.order_id)
    FROM orders o
    WHERE o.status IN ('pending','preparing','ready')
    ORDER BY o.created_at;
$$;


ALTER FUNCTION public.fn_kitchen_queue() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- TOC entry 232 (class 1259 OID 17152)
-- Name: addons; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.addons (
    addon_id integer NOT NULL,
    category_id integer NOT NULL,
    addon_name character varying(50) NOT NULL,
    price numeric(10,2) NOT NULL,
    ingredient_id integer,
    qty_used numeric(12,3) DEFAULT 0 NOT NULL,
    is_available boolean DEFAULT true NOT NULL,
    CONSTRAINT addons_price_check CHECK ((price >= (0)::numeric)),
    CONSTRAINT addons_qty_used_check CHECK ((qty_used >= (0)::numeric))
);


ALTER TABLE public.addons OWNER TO postgres;

--
-- TOC entry 255 (class 1255 OID 17527)
-- Name: fn_list_addons(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_addons() RETURNS SETOF public.addons
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM addons ORDER BY category_id, addon_name$$;


ALTER FUNCTION public.fn_list_addons() OWNER TO postgres;

--
-- TOC entry 225 (class 1259 OID 17083)
-- Name: categories; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.categories (
    category_id integer NOT NULL,
    category_name character varying(50) NOT NULL
);


ALTER TABLE public.categories OWNER TO postgres;

--
-- TOC entry 307 (class 1255 OID 17523)
-- Name: fn_list_categories(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_categories() RETURNS SETOF public.categories
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM categories ORDER BY category_name$$;


ALTER FUNCTION public.fn_list_categories() OWNER TO postgres;

--
-- TOC entry 234 (class 1259 OID 17181)
-- Name: discounts; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.discounts (
    discount_id integer NOT NULL,
    discount_name character varying(100) NOT NULL,
    discount_type character varying(10) NOT NULL,
    discount_value numeric(10,2) NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    created_by integer NOT NULL,
    CONSTRAINT discounts_check CHECK ((((discount_type)::text <> 'percent'::text) OR (discount_value <= (100)::numeric))),
    CONSTRAINT discounts_discount_type_check CHECK (((discount_type)::text = ANY ((ARRAY['percent'::character varying, 'fixed'::character varying])::text[]))),
    CONSTRAINT discounts_discount_value_check CHECK ((discount_value >= (0)::numeric))
);


ALTER TABLE public.discounts OWNER TO postgres;

--
-- TOC entry 350 (class 1255 OID 17528)
-- Name: fn_list_discounts(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_discounts() RETURNS SETOF public.discounts
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM discounts ORDER BY discount_name$$;


ALTER FUNCTION public.fn_list_discounts() OWNER TO postgres;

--
-- TOC entry 246 (class 1259 OID 17361)
-- Name: expenses; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.expenses (
    expense_id integer NOT NULL,
    user_id integer NOT NULL,
    category character varying(30) NOT NULL,
    description character varying(200),
    amount numeric(10,2) NOT NULL,
    expense_date date DEFAULT CURRENT_DATE NOT NULL,
    CONSTRAINT expenses_amount_check CHECK ((amount >= (0)::numeric))
);


ALTER TABLE public.expenses OWNER TO postgres;

--
-- TOC entry 262 (class 1255 OID 17529)
-- Name: fn_list_expenses(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_expenses(p_from date, p_to date) RETURNS SETOF public.expenses
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM expenses WHERE expense_date BETWEEN p_from AND p_to ORDER BY expense_date DESC$$;


ALTER FUNCTION public.fn_list_expenses(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 229 (class 1259 OID 17113)
-- Name: ingredients; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.ingredients (
    ingredient_id integer NOT NULL,
    ingredient_name character varying(100) NOT NULL,
    unit character varying(10) NOT NULL,
    stock_qty numeric(12,2) DEFAULT 0 NOT NULL,
    reorder_level numeric(12,2) DEFAULT 0 NOT NULL,
    cost_per_unit numeric(10,4) DEFAULT 0 NOT NULL,
    CONSTRAINT ingredients_cost_per_unit_check CHECK ((cost_per_unit >= (0)::numeric)),
    CONSTRAINT ingredients_reorder_level_check CHECK ((reorder_level >= (0)::numeric))
);


ALTER TABLE public.ingredients OWNER TO postgres;

--
-- TOC entry 252 (class 1255 OID 17525)
-- Name: fn_list_ingredients(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_ingredients() RETURNS SETOF public.ingredients
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM ingredients ORDER BY ingredient_name$$;


ALTER FUNCTION public.fn_list_ingredients() OWNER TO postgres;

--
-- TOC entry 227 (class 1259 OID 17094)
-- Name: menu_items; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.menu_items (
    item_id integer NOT NULL,
    category_id integer NOT NULL,
    item_name character varying(100) NOT NULL,
    price numeric(10,2) NOT NULL,
    is_available boolean DEFAULT true NOT NULL,
    CONSTRAINT menu_items_price_check CHECK ((price >= (0)::numeric))
);


ALTER TABLE public.menu_items OWNER TO postgres;

--
-- TOC entry 366 (class 1255 OID 17524)
-- Name: fn_list_menu(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_menu() RETURNS SETOF public.menu_items
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM menu_items ORDER BY item_name$$;


ALTER FUNCTION public.fn_list_menu() OWNER TO postgres;

--
-- TOC entry 230 (class 1259 OID 17132)
-- Name: recipes; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.recipes (
    item_id integer NOT NULL,
    ingredient_id integer NOT NULL,
    qty_used numeric(12,3) NOT NULL,
    CONSTRAINT recipes_qty_used_check CHECK ((qty_used > (0)::numeric))
);


ALTER TABLE public.recipes OWNER TO postgres;

--
-- TOC entry 258 (class 1255 OID 17526)
-- Name: fn_list_recipe(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_recipe(p_item_id integer) RETURNS SETOF public.recipes
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT * FROM recipes WHERE item_id = p_item_id ORDER BY ingredient_id$$;


ALTER FUNCTION public.fn_list_recipe(p_item_id integer) OWNER TO postgres;

--
-- TOC entry 304 (class 1255 OID 17530)
-- Name: fn_list_users(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_list_users() RETURNS TABLE(user_id integer, full_name character varying, username character varying, role character varying, is_active boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT u.user_id, u.full_name, u.username, u.role, u.is_active FROM users u ORDER BY u.full_name$$;


ALTER FUNCTION public.fn_list_users() OWNER TO postgres;

--
-- TOC entry 260 (class 1255 OID 17470)
-- Name: fn_login(character varying, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_login(p_username character varying, p_password text) RETURNS TABLE(user_id integer, full_name character varying, role character varying)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT u.user_id, u.full_name, u.role FROM users u
    WHERE u.username = lower(p_username) AND u.is_active
      AND u.password_hash = crypt(p_password, u.password_hash);
$$;


ALTER FUNCTION public.fn_login(p_username character varying, p_password text) OWNER TO postgres;

--
-- TOC entry 305 (class 1255 OID 17490)
-- Name: fn_low_stock(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_low_stock() RETURNS TABLE(ingredient_id integer, ingredient_name character varying, stock_qty numeric, reorder_level numeric, unit character varying)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT i.ingredient_id, i.ingredient_name, i.stock_qty, i.reorder_level, i.unit
    FROM ingredients i WHERE i.stock_qty <= i.reorder_level
    ORDER BY i.ingredient_name;
$$;


ALTER FUNCTION public.fn_low_stock() OWNER TO postgres;

--
-- TOC entry 332 (class 1255 OID 17477)
-- Name: fn_order_details(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_order_details(p_order_id integer) RETURNS TABLE(order_item_id integer, item_name character varying, quantity integer, unit_price numeric, addon_list text, customization character varying, line_total numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT oi.order_item_id, m.item_name, oi.quantity, oi.unit_price,
           (SELECT string_agg(a.addon_name || CASE WHEN x.quantity > 1 THEN ' x' || x.quantity ELSE '' END,
                              ', ' ORDER BY a.addon_name)
              FROM order_item_addons x JOIN addons a ON a.addon_id = x.addon_id
             WHERE x.order_item_id = oi.order_item_id),
           oi.customization, oi.line_total
    FROM order_items oi JOIN menu_items m ON m.item_id = oi.item_id
    WHERE oi.order_id = p_order_id
    ORDER BY oi.order_item_id;
$$;


ALTER FUNCTION public.fn_order_details(p_order_id integer) OWNER TO postgres;

--
-- TOC entry 348 (class 1255 OID 17437)
-- Name: fn_order_ingredient_usage(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_order_ingredient_usage(p_order_id integer) RETURNS TABLE(ingredient_id integer, used numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT u.ingredient_id, SUM(u.used)
    FROM (
        SELECT r.ingredient_id, r.qty_used * oi.quantity AS used
        FROM order_items oi JOIN recipes r ON r.item_id = oi.item_id
        WHERE oi.order_id = p_order_id
        UNION ALL
        SELECT a.ingredient_id, a.qty_used * oia.quantity * oi.quantity
        FROM order_items oi
        JOIN order_item_addons oia ON oia.order_item_id = oi.order_item_id
        JOIN addons a ON a.addon_id = oia.addon_id
        WHERE oi.order_id = p_order_id AND a.ingredient_id IS NOT NULL
    ) u
    GROUP BY u.ingredient_id;
$$;


ALTER FUNCTION public.fn_order_ingredient_usage(p_order_id integer) OWNER TO postgres;

--
-- TOC entry 330 (class 1255 OID 17478)
-- Name: fn_order_summary(integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_order_summary(p_order_id integer) RETURNS TABLE(order_no character varying, created_at timestamp with time zone, cashier character varying, order_type character varying, status character varying, subtotal numeric, discount_name character varying, discount_amount numeric, total_amount numeric, method character varying, amount_paid numeric, change_given numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.order_no, o.created_at, u.full_name, o.order_type, o.status,
           o.total_amount + o.discount_amount, d.discount_name, o.discount_amount, o.total_amount,
           p.method, p.amount_paid, p.change_given
    FROM orders o
    JOIN users u ON u.user_id = o.user_id
    LEFT JOIN discounts d ON d.discount_id = o.discount_id
    LEFT JOIN payments p ON p.order_id = o.order_id
    WHERE o.order_id = p_order_id;
$$;


ALTER FUNCTION public.fn_order_summary(p_order_id integer) OWNER TO postgres;

--
-- TOC entry 261 (class 1255 OID 17532)
-- Name: fn_orders_count(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_orders_count() RETURNS bigint
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$SELECT count(*) FROM orders$$;


ALTER FUNCTION public.fn_orders_count() OWNER TO postgres;

--
-- TOC entry 313 (class 1255 OID 17531)
-- Name: fn_orders_page(integer, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_orders_page(p_limit integer, p_offset integer) RETURNS TABLE(order_id integer, order_no character varying, created_at timestamp with time zone, cashier character varying, order_type character varying, status character varying, method character varying, total_amount numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.order_id, o.order_no, o.created_at, u.full_name, o.order_type, o.status, p.method, o.total_amount
    FROM (SELECT * FROM orders
          ORDER BY order_id DESC
          LIMIT LEAST(GREATEST(p_limit, 1), 100)      -- never more than 100 rows, whatever the caller asks
          OFFSET GREATEST(p_offset, 0)) o
    JOIN users u ON u.user_id = o.user_id
    LEFT JOIN payments p ON p.order_id = o.order_id
    ORDER BY o.order_id DESC
$$;


ALTER FUNCTION public.fn_orders_page(p_limit integer, p_offset integer) OWNER TO postgres;

--
-- TOC entry 268 (class 1255 OID 17475)
-- Name: fn_preview_order(jsonb, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_preview_order(p_items jsonb, p_discount_id integer DEFAULT NULL::integer) RETURNS TABLE(subtotal numeric, discount_amount numeric, total numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    WITH lines AS (
        SELECT j.quantity * (m.price + COALESCE((
                   SELECT SUM(a.price * COALESCE((ad ->> 'quantity')::INT, 1))
                   FROM jsonb_array_elements(COALESCE(j.addons, '[]'::jsonb)) ad
                   JOIN addons a ON a.addon_id = (ad ->> 'addon_id')::INT), 0)) AS line
        FROM jsonb_to_recordset(p_items) AS j(item_id INT, quantity INT, addons JSONB)
        JOIN menu_items m ON m.item_id = j.item_id
    ), s AS (SELECT COALESCE(SUM(line), 0) AS sub FROM lines)
    SELECT s.sub, fn_discount_amount(p_discount_id, s.sub), s.sub - fn_discount_amount(p_discount_id, s.sub)
    FROM s;
$$;


ALTER FUNCTION public.fn_preview_order(p_items jsonb, p_discount_id integer) OWNER TO postgres;

--
-- TOC entry 344 (class 1255 OID 17489)
-- Name: fn_profit_report(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_profit_report(p_from date, p_to date) RETURNS TABLE(total_sales numeric, food_cost numeric, gross_profit numeric, total_expenses numeric, net_profit numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    WITH s AS (
        SELECT COALESCE(SUM(o.total_amount), 0) AS v FROM orders o
        WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    ), c AS (
        SELECT COALESCE(SUM(x.cost), 0) AS v FROM (
            SELECT r.qty_used * i.cost_per_unit * oi.quantity AS cost
            FROM orders o
            JOIN order_items oi ON oi.order_id = o.order_id
            JOIN recipes r      ON r.item_id = oi.item_id
            JOIN ingredients i  ON i.ingredient_id = r.ingredient_id
            WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
            UNION ALL
            SELECT a.qty_used * i.cost_per_unit * oia.quantity * oi.quantity
            FROM orders o
            JOIN order_items oi        ON oi.order_id = o.order_id
            JOIN order_item_addons oia ON oia.order_item_id = oi.order_item_id
            JOIN addons a              ON a.addon_id = oia.addon_id
            JOIN ingredients i         ON i.ingredient_id = a.ingredient_id
            WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
        ) x
    ), e AS (
        SELECT COALESCE(SUM(ex.amount), 0) AS v FROM expenses ex
        WHERE ex.expense_date BETWEEN p_from AND p_to
    )
    SELECT s.v, c.v, s.v - c.v, e.v, s.v - c.v - e.v FROM s, c, e;
$$;


ALTER FUNCTION public.fn_profit_report(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 329 (class 1255 OID 17482)
-- Name: fn_sales_by_category(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_sales_by_category(p_from date, p_to date) RETURNS TABLE(category_name character varying, units_sold bigint, revenue numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT c.category_name, SUM(oi.quantity), SUM(oi.line_total)
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN menu_items m   ON m.item_id = oi.item_id
    JOIN categories c   ON c.category_id = m.category_id
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY c.category_name
    ORDER BY 3 DESC;
$$;


ALTER FUNCTION public.fn_sales_by_category(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 372 (class 1255 OID 17485)
-- Name: fn_sales_by_hour(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_sales_by_hour(p_from date, p_to date) RETURNS TABLE(hour_of_day integer, total_orders bigint, total_sales numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT EXTRACT(HOUR FROM o.created_at)::INT, COUNT(*), SUM(o.total_amount)
    FROM orders o
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY 1
    ORDER BY 1;
$$;


ALTER FUNCTION public.fn_sales_by_hour(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 337 (class 1255 OID 17483)
-- Name: fn_sales_by_order_type(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_sales_by_order_type(p_from date, p_to date) RETURNS TABLE(order_type character varying, total_orders bigint, total_sales numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.order_type, COUNT(*), SUM(o.total_amount)
    FROM orders o
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY o.order_type
    ORDER BY 3 DESC;
$$;


ALTER FUNCTION public.fn_sales_by_order_type(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 279 (class 1255 OID 17484)
-- Name: fn_sales_by_payment(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_sales_by_payment(p_from date, p_to date) RETURNS TABLE(method character varying, total_orders bigint, total_sales numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT p.method, COUNT(*), SUM(o.total_amount)
    FROM orders o JOIN payments p ON p.order_id = o.order_id
    WHERE o.status <> 'voided' AND p.status = 'paid'
      AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY p.method
    ORDER BY 3 DESC;
$$;


ALTER FUNCTION public.fn_sales_by_payment(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 339 (class 1255 OID 17481)
-- Name: fn_sales_report(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_sales_report(p_from date, p_to date) RETURNS TABLE(sales_date date, total_orders bigint, total_sales numeric, avg_order numeric)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.created_at::date, COUNT(*), SUM(o.total_amount), ROUND(AVG(o.total_amount), 2)
    FROM orders o
    WHERE o.status <> 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    GROUP BY o.created_at::date
    ORDER BY 1;
$$;


ALTER FUNCTION public.fn_sales_report(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 358 (class 1255 OID 17472)
-- Name: fn_search_menu(text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_search_menu(p_keyword text) RETURNS TABLE(item_id integer, item_name character varying, category_name character varying, price numeric, is_available boolean)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT m.item_id, m.item_name, c.category_name, m.price, m.is_available
    FROM menu_items m JOIN categories c ON c.category_id = m.category_id
    WHERE m.item_name ILIKE '%' || p_keyword || '%'
    ORDER BY m.item_name;
$$;


ALTER FUNCTION public.fn_search_menu(p_keyword text) OWNER TO postgres;

--
-- TOC entry 286 (class 1255 OID 17480)
-- Name: fn_search_orders(character varying, character varying, date, date, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_search_orders(p_order_no character varying DEFAULT NULL::character varying, p_status character varying DEFAULT NULL::character varying, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_limit integer DEFAULT 50) RETURNS TABLE(order_id integer, order_no character varying, order_type character varying, status character varying, total_amount numeric, created_at timestamp with time zone)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.order_id, o.order_no, o.order_type, o.status, o.total_amount, o.created_at
    FROM orders o
    WHERE (p_order_no IS NULL OR o.order_no LIKE p_order_no || '%')
      AND (p_status   IS NULL OR o.status = p_status)
      AND (p_from     IS NULL OR o.created_at >= p_from)
      AND (p_to       IS NULL OR o.created_at <  p_to + 1)
    ORDER BY o.created_at DESC
    LIMIT p_limit;
$$;


ALTER FUNCTION public.fn_search_orders(p_order_no character varying, p_status character varying, p_from date, p_to date, p_limit integer) OWNER TO postgres;

--
-- TOC entry 295 (class 1255 OID 17492)
-- Name: fn_stock_count_variance(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_stock_count_variance(p_from date, p_to date) RETURNS TABLE(counted_at timestamp with time zone, ingredient_name character varying, expected_qty numeric, actual_qty numeric, variance numeric, counted_by character varying)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT l.created_at, i.ingredient_name, l.expected_qty, l.actual_qty, l.actual_qty - l.expected_qty, u.full_name
    FROM inventory_logs l
    JOIN ingredients i ON i.ingredient_id = l.ingredient_id
    JOIN users u       ON u.user_id = l.user_id
    WHERE l.log_type = 'count' AND l.created_at >= p_from AND l.created_at < p_to + 1
    ORDER BY l.created_at DESC;
$$;


ALTER FUNCTION public.fn_stock_count_variance(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 282 (class 1255 OID 17454)
-- Name: fn_trg_addon_recalc(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_addon_recalc() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    UPDATE order_items SET quantity = quantity
     WHERE order_item_id = COALESCE(NEW.order_item_id, OLD.order_item_id);
    RETURN NULL;
END $$;


ALTER FUNCTION public.fn_trg_addon_recalc() OWNER TO postgres;

--
-- TOC entry 302 (class 1255 OID 17441)
-- Name: fn_trg_audit(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_audit() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_by INT := NULLIF(current_setting('nomi.user_id', true), '')::INT;
        v_row JSONB;
BEGIN
    IF TG_OP = 'DELETE' THEN v_row := to_jsonb(OLD); ELSE v_row := to_jsonb(NEW); END IF;
    INSERT INTO audit_logs (table_name, record_id, action, old_data, new_data, changed_by)
    VALUES (TG_TABLE_NAME, v_row ->> TG_ARGV[0], TG_OP,
            CASE WHEN TG_OP IN ('UPDATE','DELETE') THEN to_jsonb(OLD) - 'password_hash' END,
            CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN to_jsonb(NEW) - 'password_hash' END,
            v_by);
    RETURN NULL;
END $$;


ALTER FUNCTION public.fn_trg_audit() OWNER TO postgres;

--
-- TOC entry 254 (class 1255 OID 17462)
-- Name: fn_trg_deduct_addon(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_deduct_addon() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_ing INT; v_qty NUMERIC; v_used NUMERIC; v_order INT; v_user INT;
BEGIN
    SELECT a.ingredient_id, a.qty_used, oi.quantity, oi.order_id, o.user_id
      INTO v_ing, v_qty, v_used, v_order, v_user
      FROM addons a, order_items oi JOIN orders o ON o.order_id = oi.order_id
     WHERE a.addon_id = NEW.addon_id AND oi.order_item_id = NEW.order_item_id;
    IF v_ing IS NOT NULL AND v_qty > 0 THEN
        v_used := v_qty * NEW.quantity * v_used;
        UPDATE ingredients SET stock_qty = stock_qty - v_used WHERE ingredient_id = v_ing;
        INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
        VALUES (v_ing, v_user, v_order, 'usage', -v_used);
    END IF;
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_deduct_addon() OWNER TO postgres;

--
-- TOC entry 363 (class 1255 OID 17460)
-- Name: fn_trg_deduct_item(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_deduct_item() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_user INT;
BEGIN
    SELECT o.user_id INTO v_user FROM orders o WHERE o.order_id = NEW.order_id;
    WITH upd AS (
        UPDATE ingredients i SET stock_qty = i.stock_qty - r.qty_used * NEW.quantity
          FROM recipes r
         WHERE r.item_id = NEW.item_id AND r.ingredient_id = i.ingredient_id
        RETURNING i.ingredient_id, r.qty_used * NEW.quantity AS used
    )
    INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
    SELECT upd.ingredient_id, v_user, NEW.order_id, 'usage', -upd.used FROM upd;
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_deduct_item() OWNER TO postgres;

--
-- TOC entry 346 (class 1255 OID 17452)
-- Name: fn_trg_line_total(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_line_total() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    NEW.line_total := NEW.quantity * (NEW.unit_price + COALESCE(
        (SELECT SUM(a.unit_price * a.quantity) FROM order_item_addons a
          WHERE a.order_item_id = NEW.order_item_id), 0));
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_line_total() OWNER TO postgres;

--
-- TOC entry 316 (class 1255 OID 17466)
-- Name: fn_trg_low_stock(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_low_stock() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    INSERT INTO audit_logs (table_name, record_id, action, old_data, new_data)
    VALUES ('ingredients', NEW.ingredient_id::TEXT, 'LOW_STOCK', to_jsonb(OLD), to_jsonb(NEW));
    RAISE NOTICE 'LOW STOCK: % (% % left, reorder level %)',
        NEW.ingredient_name, NEW.stock_qty, NEW.unit, NEW.reorder_level;
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_low_stock() OWNER TO postgres;

--
-- TOC entry 333 (class 1255 OID 17468)
-- Name: fn_trg_notify_order(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_notify_order() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    PERFORM pg_notify('nomi_orders',
        json_build_object('order_id', NEW.order_id, 'order_no', NEW.order_no, 'status', NEW.status)::TEXT);
    RETURN NULL;
END $$;


ALTER FUNCTION public.fn_trg_notify_order() OWNER TO postgres;

--
-- TOC entry 365 (class 1255 OID 17439)
-- Name: fn_trg_order_no(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_order_no() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF NEW.order_no IS NULL THEN
        NEW.order_no := to_char(NEW.created_at, 'YYMMDD') || '-' || lpad(NEW.order_id::TEXT, 7, '0');
    END IF;
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_order_no() OWNER TO postgres;

--
-- TOC entry 361 (class 1255 OID 17456)
-- Name: fn_trg_order_total(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_order_total() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
DECLARE v_id INT := COALESCE(NEW.order_id, OLD.order_id);
        v_sub NUMERIC; v_disc NUMERIC; v_did INT;
BEGIN
    SELECT COALESCE(SUM(oi.line_total), 0) INTO v_sub FROM order_items oi WHERE oi.order_id = v_id;
    SELECT o.discount_id INTO v_did FROM orders o WHERE o.order_id = v_id;
    v_disc := fn_discount_amount(v_did, v_sub);
    UPDATE orders SET discount_amount = v_disc, total_amount = v_sub - v_disc WHERE order_id = v_id;
    RETURN NULL;
END $$;


ALTER FUNCTION public.fn_trg_order_total() OWNER TO postgres;

--
-- TOC entry 352 (class 1255 OID 17464)
-- Name: fn_trg_restore_stock(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_restore_stock() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    WITH upd AS (
        UPDATE ingredients i SET stock_qty = i.stock_qty + u.used
          FROM fn_order_ingredient_usage(NEW.order_id) u
         WHERE i.ingredient_id = u.ingredient_id
        RETURNING i.ingredient_id, u.used
    )
    INSERT INTO inventory_logs (ingredient_id, user_id, order_id, log_type, quantity)
    SELECT upd.ingredient_id, NEW.voided_by_user_id, NEW.order_id, 'void', upd.used FROM upd;
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_restore_stock() OWNER TO postgres;

--
-- TOC entry 326 (class 1255 OID 17458)
-- Name: fn_trg_status_guard(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_trg_status_guard() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    IF OLD.status IN ('completed','voided') THEN
        RAISE EXCEPTION 'Order % is already % and cannot change status', OLD.order_no, OLD.status;
    END IF;
    IF (OLD.status, NEW.status) NOT IN (('pending','preparing'), ('preparing','ready'),
        ('ready','completed'), ('pending','voided'), ('preparing','voided'), ('ready','voided')) THEN
        RAISE EXCEPTION 'Invalid status change: % -> %', OLD.status, NEW.status;
    END IF;
    RETURN NEW;
END $$;


ALTER FUNCTION public.fn_trg_status_guard() OWNER TO postgres;

--
-- TOC entry 265 (class 1255 OID 17488)
-- Name: fn_voided_orders(date, date); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.fn_voided_orders(p_from date, p_to date) RETURNS TABLE(order_no character varying, created_at timestamp with time zone, total_amount numeric, void_reason character varying, voided_by character varying, voided_at timestamp with time zone)
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
    SELECT o.order_no, o.created_at, o.total_amount, o.void_reason, u.full_name, o.voided_at
    FROM orders o JOIN users u ON u.user_id = o.voided_by_user_id
    WHERE o.status = 'voided' AND o.created_at >= p_from AND o.created_at < p_to + 1
    ORDER BY o.created_at DESC;
$$;


ALTER FUNCTION public.fn_voided_orders(p_from date, p_to date) OWNER TO postgres;

--
-- TOC entry 345 (class 1255 OID 17496)
-- Name: sp_add_order_items(integer, jsonb); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_add_order_items(IN p_order_id integer, IN p_items jsonb)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE
    v_item JSONB; v_addon JSONB; v_menu menu_items%ROWTYPE; v_ad addons%ROWTYPE;
    v_oi INT; v_qty INT;
BEGIN
    IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
        RAISE EXCEPTION 'An order must contain at least one item';
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
        v_qty := (v_item ->> 'quantity')::INT;
        IF v_qty IS NULL OR v_qty <= 0 THEN
            RAISE EXCEPTION 'Invalid quantity for item %', v_item ->> 'item_id';
        END IF;
        SELECT * INTO v_menu FROM menu_items WHERE item_id = (v_item ->> 'item_id')::INT;
        IF NOT FOUND THEN RAISE EXCEPTION 'Menu item % does not exist', v_item ->> 'item_id'; END IF;
        IF NOT v_menu.is_available THEN RAISE EXCEPTION '% is currently unavailable', v_menu.item_name; END IF;

        INSERT INTO order_items (order_id, item_id, quantity, unit_price, customization)
        VALUES (p_order_id, v_menu.item_id, v_qty, v_menu.price, NULLIF(v_item ->> 'customization', ''))
        RETURNING order_item_id INTO v_oi;

        FOR v_addon IN SELECT * FROM jsonb_array_elements(COALESCE(v_item -> 'addons', '[]'::jsonb)) LOOP
            SELECT * INTO v_ad FROM addons WHERE addon_id = (v_addon ->> 'addon_id')::INT;
            IF NOT FOUND OR NOT v_ad.is_available OR v_ad.category_id <> v_menu.category_id THEN
                RAISE EXCEPTION 'Add-on % is not available for %', v_addon ->> 'addon_id', v_menu.item_name;
            END IF;
            INSERT INTO order_item_addons (order_item_id, addon_id, quantity, unit_price)
            VALUES (v_oi, v_ad.addon_id, COALESCE((v_addon ->> 'quantity')::INT, 1), v_ad.price);
        END LOOP;
    END LOOP;
END $$;


ALTER PROCEDURE public.sp_add_order_items(IN p_order_id integer, IN p_items jsonb) OWNER TO postgres;

--
-- TOC entry 256 (class 1255 OID 17516)
-- Name: sp_count_stock(integer, numeric, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_count_stock(IN p_ingredient_id integer, IN p_actual_qty numeric, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_expected NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_actual_qty IS NULL OR p_actual_qty < 0 THEN RAISE EXCEPTION 'Counted quantity cannot be negative'; END IF;
    SELECT stock_qty INTO v_expected FROM ingredients WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    UPDATE ingredients SET stock_qty = p_actual_qty WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, expected_qty, actual_qty)
    VALUES (p_ingredient_id, p_user_id, 'count', p_actual_qty - v_expected, v_expected, p_actual_qty);
END $$;


ALTER PROCEDURE public.sp_count_stock(IN p_ingredient_id integer, IN p_actual_qty numeric, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 272 (class 1255 OID 17505)
-- Name: sp_create_addon(integer, character varying, numeric, integer, numeric, integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_addon(IN p_category_id integer, IN p_addon_name character varying, IN p_price numeric, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer, INOUT p_addon_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    IF p_ingredient_id IS NOT NULL AND COALESCE(p_qty_used, 0) <= 0 THEN
        RAISE EXCEPTION 'Quantity used must be greater than 0 when an ingredient is linked';
    END IF;
    INSERT INTO addons (category_id, addon_name, price, ingredient_id, qty_used)
    VALUES (p_category_id, trim(p_addon_name), p_price, p_ingredient_id, COALESCE(p_qty_used, 0))
    RETURNING addon_id INTO p_addon_id;
EXCEPTION
    WHEN unique_violation THEN RAISE EXCEPTION 'Add-on "%" already exists for this category', p_addon_name;
    WHEN foreign_key_violation THEN RAISE EXCEPTION 'Category or ingredient does not exist';
END $$;


ALTER PROCEDURE public.sp_create_addon(IN p_category_id integer, IN p_addon_name character varying, IN p_price numeric, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer, INOUT p_addon_id integer) OWNER TO postgres;

--
-- TOC entry 285 (class 1255 OID 17501)
-- Name: sp_create_cash_report(integer, date, numeric, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_cash_report(IN p_user_id integer, IN p_report_date date, IN p_actual_cash numeric, INOUT p_report_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF p_report_date IS NULL OR p_report_date > CURRENT_DATE THEN RAISE EXCEPTION 'Report date cannot be in the future'; END IF;
    IF p_actual_cash IS NULL OR p_actual_cash < 0 THEN RAISE EXCEPTION 'Counted cash cannot be negative'; END IF;
    INSERT INTO cash_reports (user_id, report_date, expected_cash, actual_cash)
    VALUES (p_user_id, p_report_date, fn_cash_expected(p_user_id, p_report_date), p_actual_cash)
    RETURNING report_id INTO p_report_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'A cash report for % already exists for this cashier', p_report_date;
END $$;


ALTER PROCEDURE public.sp_create_cash_report(IN p_user_id integer, IN p_report_date date, IN p_actual_cash numeric, INOUT p_report_id integer) OWNER TO postgres;

--
-- TOC entry 340 (class 1255 OID 17509)
-- Name: sp_create_discount(integer, character varying, character varying, numeric, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_discount(IN p_user_id integer, IN p_name character varying, IN p_type character varying, IN p_value numeric, INOUT p_discount_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_name), '') = '' THEN RAISE EXCEPTION 'Discount name is required'; END IF;
    IF p_type NOT IN ('percent','fixed') THEN RAISE EXCEPTION 'Discount type must be percent or fixed'; END IF;
    IF p_value IS NULL OR p_value <= 0 THEN RAISE EXCEPTION 'Discount value must be greater than 0'; END IF;
    IF p_type = 'percent' AND p_value > 100 THEN RAISE EXCEPTION 'A percent discount cannot exceed 100'; END IF;
    INSERT INTO discounts (discount_name, discount_type, discount_value, created_by)
    VALUES (trim(p_name), p_type, p_value, p_user_id)
    RETURNING discount_id INTO p_discount_id;
END $$;


ALTER PROCEDURE public.sp_create_discount(IN p_user_id integer, IN p_name character varying, IN p_type character varying, IN p_value numeric, INOUT p_discount_id integer) OWNER TO postgres;

--
-- TOC entry 270 (class 1255 OID 17517)
-- Name: sp_create_expense(integer, character varying, character varying, numeric, date, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_expense(IN p_user_id integer, IN p_category character varying, IN p_description character varying, IN p_amount numeric, IN p_expense_date date DEFAULT CURRENT_DATE, INOUT p_expense_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_category), '') = '' THEN RAISE EXCEPTION 'Expense category is required'; END IF;
    IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'Amount must be greater than 0'; END IF;
    IF p_expense_date > CURRENT_DATE THEN RAISE EXCEPTION 'Expense date cannot be in the future'; END IF;
    INSERT INTO expenses (user_id, category, description, amount, expense_date)
    VALUES (p_user_id, trim(p_category), p_description, p_amount, COALESCE(p_expense_date, CURRENT_DATE))
    RETURNING expense_id INTO p_expense_id;
END $$;


ALTER PROCEDURE public.sp_create_expense(IN p_user_id integer, IN p_category character varying, IN p_description character varying, IN p_amount numeric, IN p_expense_date date, INOUT p_expense_id integer) OWNER TO postgres;

--
-- TOC entry 322 (class 1255 OID 17512)
-- Name: sp_create_ingredient(character varying, character varying, numeric, numeric, numeric, integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_ingredient(IN p_name character varying, IN p_unit character varying, IN p_stock_qty numeric, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer, INOUT p_ingredient_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_name), '') = '' OR COALESCE(trim(p_unit), '') = '' THEN
        RAISE EXCEPTION 'Ingredient name and unit are required';
    END IF;
    IF COALESCE(p_stock_qty, 0) < 0 OR COALESCE(p_reorder_level, 0) < 0 OR COALESCE(p_cost_per_unit, 0) < 0 THEN
        RAISE EXCEPTION 'Stock, reorder level and cost cannot be negative';
    END IF;
    INSERT INTO ingredients (ingredient_name, unit, stock_qty, reorder_level, cost_per_unit)
    VALUES (trim(p_name), trim(p_unit), COALESCE(p_stock_qty, 0), COALESCE(p_reorder_level, 0), COALESCE(p_cost_per_unit, 0))
    RETURNING ingredient_id INTO p_ingredient_id;
    IF COALESCE(p_stock_qty, 0) > 0 THEN
        INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, unit_cost)
        VALUES (p_ingredient_id, p_user_id, 'stock_in', p_stock_qty, p_cost_per_unit);
    END IF;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Ingredient "%" already exists', p_name;
END $$;


ALTER PROCEDURE public.sp_create_ingredient(IN p_name character varying, IN p_unit character varying, IN p_stock_qty numeric, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer, INOUT p_ingredient_id integer) OWNER TO postgres;

--
-- TOC entry 297 (class 1255 OID 17502)
-- Name: sp_create_menu_item(integer, character varying, numeric, integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_menu_item(IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_user_id integer, INOUT p_item_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF COALESCE(trim(p_item_name), '') = '' THEN RAISE EXCEPTION 'Item name is required'; END IF;
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    INSERT INTO menu_items (category_id, item_name, price) VALUES (p_category_id, trim(p_item_name), p_price)
    RETURNING item_id INTO p_item_id;
EXCEPTION WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Category % does not exist', p_category_id;
END $$;


ALTER PROCEDURE public.sp_create_menu_item(IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_user_id integer, INOUT p_item_id integer) OWNER TO postgres;

--
-- TOC entry 311 (class 1255 OID 17497)
-- Name: sp_create_order(integer, character varying, integer, jsonb, character varying, numeric, character varying, uuid, boolean, timestamp with time zone, character varying, integer, numeric); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_order(IN p_user_id integer, IN p_order_type character varying, IN p_discount_id integer, IN p_items jsonb, IN p_payment_method character varying, IN p_amount_paid numeric, IN p_provider_ref character varying DEFAULT NULL::character varying, IN p_client_uuid uuid DEFAULT NULL::uuid, IN p_is_offline boolean DEFAULT false, IN p_created_at timestamp with time zone DEFAULT NULL::timestamp with time zone, IN p_order_no character varying DEFAULT NULL::character varying, INOUT p_order_id integer DEFAULT NULL::integer, INOUT p_change numeric DEFAULT 0)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_uuid UUID := COALESCE(p_client_uuid, gen_random_uuid());
        v_total NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF p_order_type NOT IN ('dine_in','takeout') THEN
        RAISE EXCEPTION 'Order type must be dine_in or takeout (got %)', p_order_type;
    END IF;
    IF p_payment_method NOT IN ('cash','ewallet','card') THEN
        RAISE EXCEPTION 'Payment method must be cash, ewallet or card';
    END IF;
    IF p_is_offline AND p_payment_method <> 'cash' THEN
        RAISE EXCEPTION 'Offline orders accept cash only';
    END IF;
    IF p_discount_id IS NOT NULL AND NOT EXISTS
       (SELECT 1 FROM discounts WHERE discount_id = p_discount_id AND is_active) THEN
        RAISE EXCEPTION 'Discount % does not exist or is not active', p_discount_id;
    END IF;

    SELECT o.order_id INTO p_order_id FROM orders o WHERE o.client_uuid = v_uuid;
    IF FOUND THEN
        SELECT COALESCE(p.change_given, 0) INTO p_change FROM payments p WHERE p.order_id = p_order_id;
        RETURN;
    END IF;

    INSERT INTO orders (client_uuid, order_no, user_id, discount_id, order_type, status, is_offline,
                        created_at, synced_at)
    VALUES (v_uuid, NULLIF(trim(p_order_no), ''), p_user_id, p_discount_id, p_order_type,
            CASE WHEN p_is_offline THEN 'completed' ELSE 'pending' END, p_is_offline,
            COALESCE(p_created_at, now()), CASE WHEN p_is_offline THEN now() END)
    RETURNING order_id INTO p_order_id;

    CALL sp_add_order_items(p_order_id, p_items);

    SELECT o.total_amount INTO v_total FROM orders o WHERE o.order_id = p_order_id;
    IF p_amount_paid IS NULL OR p_amount_paid < v_total THEN
        RAISE EXCEPTION 'Amount paid (%) is less than the total (%)', p_amount_paid, v_total;
    END IF;
    IF p_payment_method <> 'cash' THEN
        IF p_amount_paid <> v_total THEN RAISE EXCEPTION 'Card and e-wallet payments must equal the total (%)', v_total; END IF;
        IF COALESCE(trim(p_provider_ref), '') = '' THEN RAISE EXCEPTION 'Provider reference is required for % payments', p_payment_method; END IF;
    END IF;
    p_change := CASE WHEN p_payment_method = 'cash' THEN p_amount_paid - v_total ELSE 0 END;

    INSERT INTO payments (order_id, method, amount_paid, change_given, status, provider_ref, paid_at)
    VALUES (p_order_id, p_payment_method, p_amount_paid, p_change, 'paid', p_provider_ref,
            COALESCE(p_created_at, now()));
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Order number "%" is already used', p_order_no;
END $$;


ALTER PROCEDURE public.sp_create_order(IN p_user_id integer, IN p_order_type character varying, IN p_discount_id integer, IN p_items jsonb, IN p_payment_method character varying, IN p_amount_paid numeric, IN p_provider_ref character varying, IN p_client_uuid uuid, IN p_is_offline boolean, IN p_created_at timestamp with time zone, IN p_order_no character varying, INOUT p_order_id integer, INOUT p_change numeric) OWNER TO postgres;

--
-- TOC entry 349 (class 1255 OID 17519)
-- Name: sp_create_user(integer, character varying, character varying, text, character varying, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_create_user(IN p_admin_id integer, IN p_full_name character varying, IN p_username character varying, IN p_password text, IN p_role character varying, INOUT p_user_id integer DEFAULT NULL::integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_admin_id, ARRAY['owner']);
    IF p_role NOT IN ('owner','cashier','kitchen') THEN RAISE EXCEPTION 'Unknown role "%"', p_role; END IF;
    IF p_password IS NULL OR length(p_password) < 8 THEN RAISE EXCEPTION 'Password must be at least 8 characters'; END IF;
    INSERT INTO users (full_name, username, password_hash, role)
    VALUES (trim(p_full_name), lower(trim(p_username)), crypt(p_password, gen_salt('bf')), p_role)
    RETURNING user_id INTO p_user_id;
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'Username "%" is already taken', p_username;
END $$;


ALTER PROCEDURE public.sp_create_user(IN p_admin_id integer, IN p_full_name character varying, IN p_username character varying, IN p_password text, IN p_role character varying, INOUT p_user_id integer) OWNER TO postgres;

--
-- TOC entry 290 (class 1255 OID 17520)
-- Name: sp_deactivate_user(integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_deactivate_user(IN p_user_id integer, IN p_admin_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_admin_id, ARRAY['owner']);
    IF p_user_id = p_admin_id THEN RAISE EXCEPTION 'You cannot deactivate your own account'; END IF;
    UPDATE users SET is_active = FALSE WHERE user_id = p_user_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'User % does not exist', p_user_id; END IF;
END $$;


ALTER PROCEDURE public.sp_deactivate_user(IN p_user_id integer, IN p_admin_id integer) OWNER TO postgres;

--
-- TOC entry 296 (class 1255 OID 17511)
-- Name: sp_delete_discount(integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_delete_discount(IN p_discount_id integer, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF NOT EXISTS (SELECT 1 FROM discounts WHERE discount_id = p_discount_id) THEN
        RAISE EXCEPTION 'Discount % does not exist', p_discount_id;
    END IF;
    IF EXISTS (SELECT 1 FROM orders WHERE discount_id = p_discount_id) THEN
        UPDATE discounts SET is_active = FALSE WHERE discount_id = p_discount_id;
        RAISE NOTICE 'Discount % was used by orders: deactivated instead of deleted', p_discount_id;
    ELSE
        DELETE FROM discounts WHERE discount_id = p_discount_id;
    END IF;
END $$;


ALTER PROCEDURE public.sp_delete_discount(IN p_discount_id integer, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 267 (class 1255 OID 17518)
-- Name: sp_delete_expense(integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_delete_expense(IN p_expense_id integer, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    DELETE FROM expenses WHERE expense_id = p_expense_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Expense % does not exist', p_expense_id; END IF;
END $$;


ALTER PROCEDURE public.sp_delete_expense(IN p_expense_id integer, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 308 (class 1255 OID 17504)
-- Name: sp_delete_menu_item(integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_delete_menu_item(IN p_item_id integer, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF NOT EXISTS (SELECT 1 FROM menu_items WHERE item_id = p_item_id) THEN
        RAISE EXCEPTION 'Menu item % does not exist', p_item_id;
    END IF;
    IF EXISTS (SELECT 1 FROM order_items WHERE item_id = p_item_id) THEN
        UPDATE menu_items SET is_available = FALSE WHERE item_id = p_item_id;
        RAISE NOTICE 'Item % has sales history: marked unavailable instead of deleted', p_item_id;
    ELSE
        DELETE FROM menu_items WHERE item_id = p_item_id;
    END IF;
END $$;


ALTER PROCEDURE public.sp_delete_menu_item(IN p_item_id integer, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 266 (class 1255 OID 17515)
-- Name: sp_record_waste(integer, numeric, character varying, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_record_waste(IN p_ingredient_id integer, IN p_quantity numeric, IN p_cause character varying, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_stock NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Waste quantity must be greater than 0'; END IF;
    IF COALESCE(trim(p_cause), '') = '' THEN RAISE EXCEPTION 'The cause of the loss is required'; END IF;
    SELECT stock_qty INTO v_stock FROM ingredients WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    IF p_quantity > v_stock THEN RAISE EXCEPTION 'Cannot waste more than the stock on hand (%)', v_stock; END IF;
    UPDATE ingredients SET stock_qty = stock_qty - p_quantity WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, cause)
    VALUES (p_ingredient_id, p_user_id, 'waste', -p_quantity, trim(p_cause));
END $$;


ALTER PROCEDURE public.sp_record_waste(IN p_ingredient_id integer, IN p_quantity numeric, IN p_cause character varying, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 303 (class 1255 OID 17508)
-- Name: sp_remove_recipe_line(integer, integer, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_remove_recipe_line(IN p_item_id integer, IN p_ingredient_id integer, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    DELETE FROM recipes WHERE item_id = p_item_id AND ingredient_id = p_ingredient_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'That recipe line does not exist'; END IF;
END $$;


ALTER PROCEDURE public.sp_remove_recipe_line(IN p_item_id integer, IN p_ingredient_id integer, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 347 (class 1255 OID 17507)
-- Name: sp_set_recipe(integer, integer, numeric, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_set_recipe(IN p_item_id integer, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_qty_used IS NULL OR p_qty_used <= 0 THEN RAISE EXCEPTION 'Quantity used must be greater than 0'; END IF;
    INSERT INTO recipes (item_id, ingredient_id, qty_used) VALUES (p_item_id, p_ingredient_id, p_qty_used)
    ON CONFLICT (item_id, ingredient_id) DO UPDATE SET qty_used = EXCLUDED.qty_used;
EXCEPTION WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Menu item or ingredient does not exist';
END $$;


ALTER PROCEDURE public.sp_set_recipe(IN p_item_id integer, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 321 (class 1255 OID 17514)
-- Name: sp_stock_in(integer, numeric, numeric, character varying, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_stock_in(IN p_ingredient_id integer, IN p_quantity numeric, IN p_unit_cost numeric, IN p_supplier character varying, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
DECLARE v_stock NUMERIC; v_cost NUMERIC; v_base NUMERIC;
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_quantity IS NULL OR p_quantity <= 0 THEN RAISE EXCEPTION 'Stock-in quantity must be greater than 0'; END IF;
    IF p_unit_cost IS NULL OR p_unit_cost < 0 THEN RAISE EXCEPTION 'Cost per unit is required'; END IF;
    SELECT stock_qty, cost_per_unit INTO v_stock, v_cost FROM ingredients
     WHERE ingredient_id = p_ingredient_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
    v_base := GREATEST(v_stock, 0);
    UPDATE ingredients
       SET stock_qty = stock_qty + p_quantity,
           cost_per_unit = ROUND((v_base * v_cost + p_quantity * p_unit_cost) / (v_base + p_quantity), 4)
     WHERE ingredient_id = p_ingredient_id;
    INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, unit_cost, supplier)
    VALUES (p_ingredient_id, p_user_id, 'stock_in', p_quantity, p_unit_cost, NULLIF(trim(p_supplier), ''));
END $$;


ALTER PROCEDURE public.sp_stock_in(IN p_ingredient_id integer, IN p_quantity numeric, IN p_unit_cost numeric, IN p_supplier character varying, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 274 (class 1255 OID 17506)
-- Name: sp_update_addon(integer, numeric, boolean, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_update_addon(IN p_addon_id integer, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    UPDATE addons SET price = p_price, is_available = p_is_available WHERE addon_id = p_addon_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Add-on % does not exist', p_addon_id; END IF;
END $$;


ALTER PROCEDURE public.sp_update_addon(IN p_addon_id integer, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 276 (class 1255 OID 17510)
-- Name: sp_update_discount(integer, integer, character varying, numeric, boolean); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_update_discount(IN p_discount_id integer, IN p_user_id integer, IN p_name character varying, IN p_value numeric, IN p_is_active boolean)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_value IS NULL OR p_value <= 0 THEN RAISE EXCEPTION 'Discount value must be greater than 0'; END IF;
    UPDATE discounts SET discount_name = trim(p_name), discount_value = p_value, is_active = p_is_active
     WHERE discount_id = p_discount_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Discount % does not exist', p_discount_id; END IF;
EXCEPTION WHEN check_violation THEN
    RAISE EXCEPTION 'Invalid discount value (a percent discount cannot exceed 100)';
END $$;


ALTER PROCEDURE public.sp_update_discount(IN p_discount_id integer, IN p_user_id integer, IN p_name character varying, IN p_value numeric, IN p_is_active boolean) OWNER TO postgres;

--
-- TOC entry 336 (class 1255 OID 17513)
-- Name: sp_update_ingredient(integer, numeric, numeric, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_update_ingredient(IN p_ingredient_id integer, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_reorder_level < 0 OR p_cost_per_unit < 0 THEN RAISE EXCEPTION 'Values cannot be negative'; END IF;
    UPDATE ingredients SET reorder_level = p_reorder_level, cost_per_unit = p_cost_per_unit
     WHERE ingredient_id = p_ingredient_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Ingredient % does not exist', p_ingredient_id; END IF;
END $$;


ALTER PROCEDURE public.sp_update_ingredient(IN p_ingredient_id integer, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 335 (class 1255 OID 17503)
-- Name: sp_update_menu_item(integer, integer, character varying, numeric, boolean, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_update_menu_item(IN p_item_id integer, IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['owner']);
    IF p_price IS NULL OR p_price < 0 THEN RAISE EXCEPTION 'Price must be zero or more'; END IF;
    UPDATE menu_items SET category_id = p_category_id, item_name = trim(p_item_name),
           price = p_price, is_available = p_is_available
     WHERE item_id = p_item_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Menu item % does not exist', p_item_id; END IF;
EXCEPTION WHEN foreign_key_violation THEN
    RAISE EXCEPTION 'Category % does not exist', p_category_id;
END $$;


ALTER PROCEDURE public.sp_update_menu_item(IN p_item_id integer, IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 362 (class 1255 OID 17499)
-- Name: sp_update_order_status(integer, character varying, integer); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_update_order_status(IN p_order_id integer, IN p_new_status character varying, IN p_user_id integer)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['kitchen','cashier','owner']);
    IF p_new_status NOT IN ('preparing','ready','completed') THEN
        RAISE EXCEPTION 'Status must be preparing, ready or completed (use sp_void_order to void)';
    END IF;
    UPDATE orders SET status = p_new_status WHERE order_id = p_order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
END $$;


ALTER PROCEDURE public.sp_update_order_status(IN p_order_id integer, IN p_new_status character varying, IN p_user_id integer) OWNER TO postgres;

--
-- TOC entry 360 (class 1255 OID 17500)
-- Name: sp_void_order(integer, integer, character varying); Type: PROCEDURE; Schema: public; Owner: postgres
--

CREATE PROCEDURE public.sp_void_order(IN p_order_id integer, IN p_user_id integer, IN p_reason character varying)
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public', 'pg_temp'
    AS $$
BEGIN
    PERFORM fn_assert_role(p_user_id, ARRAY['cashier','owner']);
    IF COALESCE(trim(p_reason), '') = '' THEN RAISE EXCEPTION 'A reason is required to void an order'; END IF;
    UPDATE orders SET status = 'voided', voided_by_user_id = p_user_id,
           void_reason = trim(p_reason), voided_at = now()
     WHERE order_id = p_order_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Order % does not exist', p_order_id; END IF;
    UPDATE payments SET status = 'refunded' WHERE order_id = p_order_id AND status = 'paid';
END $$;


ALTER PROCEDURE public.sp_void_order(IN p_order_id integer, IN p_user_id integer, IN p_reason character varying) OWNER TO postgres;

--
-- TOC entry 231 (class 1259 OID 17151)
-- Name: addons_addon_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.addons_addon_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.addons_addon_id_seq OWNER TO postgres;

--
-- TOC entry 5504 (class 0 OID 0)
-- Dependencies: 231
-- Name: addons_addon_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.addons_addon_id_seq OWNED BY public.addons.addon_id;


--
-- TOC entry 250 (class 1259 OID 17403)
-- Name: audit_logs; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.audit_logs (
    audit_id bigint NOT NULL,
    table_name character varying(50) NOT NULL,
    record_id character varying(50),
    action character varying(12) NOT NULL,
    old_data jsonb,
    new_data jsonb,
    changed_by integer,
    db_user text DEFAULT SESSION_USER NOT NULL,
    changed_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT audit_logs_action_check CHECK (((action)::text = ANY ((ARRAY['INSERT'::character varying, 'UPDATE'::character varying, 'DELETE'::character varying, 'LOW_STOCK'::character varying])::text[])))
);


ALTER TABLE public.audit_logs OWNER TO postgres;

--
-- TOC entry 249 (class 1259 OID 17402)
-- Name: audit_logs_audit_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.audit_logs_audit_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.audit_logs_audit_id_seq OWNER TO postgres;

--
-- TOC entry 5505 (class 0 OID 0)
-- Dependencies: 249
-- Name: audit_logs_audit_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.audit_logs_audit_id_seq OWNED BY public.audit_logs.audit_id;


--
-- TOC entry 248 (class 1259 OID 17380)
-- Name: cash_reports; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.cash_reports (
    report_id integer NOT NULL,
    user_id integer NOT NULL,
    report_date date NOT NULL,
    expected_cash numeric(10,2) NOT NULL,
    actual_cash numeric(10,2) NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT cash_reports_actual_cash_check CHECK ((actual_cash >= (0)::numeric)),
    CONSTRAINT cash_reports_expected_cash_check CHECK ((expected_cash >= (0)::numeric))
);


ALTER TABLE public.cash_reports OWNER TO postgres;

--
-- TOC entry 247 (class 1259 OID 17379)
-- Name: cash_reports_report_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.cash_reports_report_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.cash_reports_report_id_seq OWNER TO postgres;

--
-- TOC entry 5506 (class 0 OID 0)
-- Dependencies: 247
-- Name: cash_reports_report_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.cash_reports_report_id_seq OWNED BY public.cash_reports.report_id;


--
-- TOC entry 224 (class 1259 OID 17082)
-- Name: categories_category_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.categories_category_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.categories_category_id_seq OWNER TO postgres;

--
-- TOC entry 5507 (class 0 OID 0)
-- Dependencies: 224
-- Name: categories_category_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.categories_category_id_seq OWNED BY public.categories.category_id;


--
-- TOC entry 233 (class 1259 OID 17180)
-- Name: discounts_discount_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.discounts_discount_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.discounts_discount_id_seq OWNER TO postgres;

--
-- TOC entry 5508 (class 0 OID 0)
-- Dependencies: 233
-- Name: discounts_discount_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.discounts_discount_id_seq OWNED BY public.discounts.discount_id;


--
-- TOC entry 245 (class 1259 OID 17360)
-- Name: expenses_expense_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.expenses_expense_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.expenses_expense_id_seq OWNER TO postgres;

--
-- TOC entry 5509 (class 0 OID 0)
-- Dependencies: 245
-- Name: expenses_expense_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.expenses_expense_id_seq OWNED BY public.expenses.expense_id;


--
-- TOC entry 228 (class 1259 OID 17112)
-- Name: ingredients_ingredient_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.ingredients_ingredient_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.ingredients_ingredient_id_seq OWNER TO postgres;

--
-- TOC entry 5510 (class 0 OID 0)
-- Dependencies: 228
-- Name: ingredients_ingredient_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.ingredients_ingredient_id_seq OWNED BY public.ingredients.ingredient_id;


--
-- TOC entry 244 (class 1259 OID 17329)
-- Name: inventory_logs; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.inventory_logs (
    log_id integer NOT NULL,
    ingredient_id integer NOT NULL,
    user_id integer NOT NULL,
    order_id integer,
    log_type character varying(10) NOT NULL,
    quantity numeric(12,3) NOT NULL,
    unit_cost numeric(10,4),
    supplier character varying(100),
    cause character varying(200),
    expected_qty numeric(12,3),
    actual_qty numeric(12,3),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT inventory_logs_check CHECK ((((log_type)::text <> 'waste'::text) OR (cause IS NOT NULL))),
    CONSTRAINT inventory_logs_check1 CHECK ((((log_type)::text <> 'count'::text) OR ((expected_qty IS NOT NULL) AND (actual_qty IS NOT NULL)))),
    CONSTRAINT inventory_logs_log_type_check CHECK (((log_type)::text = ANY ((ARRAY['stock_in'::character varying, 'usage'::character varying, 'waste'::character varying, 'count'::character varying, 'void'::character varying])::text[])))
);


ALTER TABLE public.inventory_logs OWNER TO postgres;

--
-- TOC entry 243 (class 1259 OID 17328)
-- Name: inventory_logs_log_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.inventory_logs_log_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.inventory_logs_log_id_seq OWNER TO postgres;

--
-- TOC entry 5511 (class 0 OID 0)
-- Dependencies: 243
-- Name: inventory_logs_log_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.inventory_logs_log_id_seq OWNED BY public.inventory_logs.log_id;


--
-- TOC entry 226 (class 1259 OID 17093)
-- Name: menu_items_item_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.menu_items_item_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.menu_items_item_id_seq OWNER TO postgres;

--
-- TOC entry 5512 (class 0 OID 0)
-- Dependencies: 226
-- Name: menu_items_item_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.menu_items_item_id_seq OWNED BY public.menu_items.item_id;


--
-- TOC entry 240 (class 1259 OID 17275)
-- Name: order_item_addons; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.order_item_addons (
    order_item_addon_id integer NOT NULL,
    order_item_id integer NOT NULL,
    addon_id integer NOT NULL,
    quantity integer DEFAULT 1 NOT NULL,
    unit_price numeric(10,2) NOT NULL,
    CONSTRAINT order_item_addons_quantity_check CHECK ((quantity > 0))
);


ALTER TABLE public.order_item_addons OWNER TO postgres;

--
-- TOC entry 239 (class 1259 OID 17274)
-- Name: order_item_addons_order_item_addon_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.order_item_addons_order_item_addon_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.order_item_addons_order_item_addon_id_seq OWNER TO postgres;

--
-- TOC entry 5513 (class 0 OID 0)
-- Dependencies: 239
-- Name: order_item_addons_order_item_addon_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.order_item_addons_order_item_addon_id_seq OWNED BY public.order_item_addons.order_item_addon_id;


--
-- TOC entry 238 (class 1259 OID 17250)
-- Name: order_items; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.order_items (
    order_item_id integer NOT NULL,
    order_id integer NOT NULL,
    item_id integer NOT NULL,
    quantity integer NOT NULL,
    unit_price numeric(10,2) NOT NULL,
    customization character varying(200),
    line_total numeric(10,2) DEFAULT 0 NOT NULL,
    CONSTRAINT order_items_quantity_check CHECK ((quantity > 0))
);


ALTER TABLE public.order_items OWNER TO postgres;

--
-- TOC entry 237 (class 1259 OID 17249)
-- Name: order_items_order_item_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.order_items_order_item_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.order_items_order_item_id_seq OWNER TO postgres;

--
-- TOC entry 5514 (class 0 OID 0)
-- Dependencies: 237
-- Name: order_items_order_item_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.order_items_order_item_id_seq OWNED BY public.order_items.order_item_id;


--
-- TOC entry 236 (class 1259 OID 17203)
-- Name: orders; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.orders (
    order_id integer NOT NULL,
    client_uuid uuid NOT NULL,
    order_no character varying(20) NOT NULL,
    user_id integer NOT NULL,
    discount_id integer,
    order_type character varying(10) NOT NULL,
    status character varying(10) DEFAULT 'pending'::character varying NOT NULL,
    is_offline boolean DEFAULT false NOT NULL,
    voided_by_user_id integer,
    void_reason character varying(200),
    voided_at timestamp with time zone,
    discount_amount numeric(10,2) DEFAULT 0 NOT NULL,
    total_amount numeric(10,2) DEFAULT 0 NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    synced_at timestamp with time zone,
    CONSTRAINT chk_offline_synced CHECK (((NOT is_offline) OR (synced_at IS NOT NULL))),
    CONSTRAINT chk_void CHECK (((((status)::text = 'voided'::text) = (voided_at IS NOT NULL)) AND (((status)::text <> 'voided'::text) OR ((void_reason IS NOT NULL) AND (voided_by_user_id IS NOT NULL))))),
    CONSTRAINT orders_discount_amount_check CHECK ((discount_amount >= (0)::numeric)),
    CONSTRAINT orders_order_type_check CHECK (((order_type)::text = ANY ((ARRAY['dine_in'::character varying, 'takeout'::character varying])::text[]))),
    CONSTRAINT orders_status_check CHECK (((status)::text = ANY ((ARRAY['pending'::character varying, 'preparing'::character varying, 'ready'::character varying, 'completed'::character varying, 'voided'::character varying])::text[]))),
    CONSTRAINT orders_total_amount_check CHECK ((total_amount >= (0)::numeric))
);


ALTER TABLE public.orders OWNER TO postgres;

--
-- TOC entry 235 (class 1259 OID 17202)
-- Name: orders_order_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.orders_order_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.orders_order_id_seq OWNER TO postgres;

--
-- TOC entry 5515 (class 0 OID 0)
-- Dependencies: 235
-- Name: orders_order_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.orders_order_id_seq OWNED BY public.orders.order_id;


--
-- TOC entry 242 (class 1259 OID 17301)
-- Name: payments; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.payments (
    payment_id integer NOT NULL,
    order_id integer NOT NULL,
    method character varying(10) NOT NULL,
    amount_paid numeric(10,2) NOT NULL,
    change_given numeric(10,2) DEFAULT 0 NOT NULL,
    status character varying(10) DEFAULT 'paid'::character varying NOT NULL,
    provider_ref character varying(100),
    paid_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT payments_amount_paid_check CHECK ((amount_paid >= (0)::numeric)),
    CONSTRAINT payments_check CHECK ((((method)::text = 'cash'::text) OR (provider_ref IS NOT NULL))),
    CONSTRAINT payments_method_check CHECK (((method)::text = ANY ((ARRAY['cash'::character varying, 'ewallet'::character varying, 'card'::character varying])::text[]))),
    CONSTRAINT payments_status_check CHECK (((status)::text = ANY ((ARRAY['pending'::character varying, 'paid'::character varying, 'failed'::character varying, 'refunded'::character varying])::text[])))
);


ALTER TABLE public.payments OWNER TO postgres;

--
-- TOC entry 241 (class 1259 OID 17300)
-- Name: payments_payment_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.payments_payment_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.payments_payment_id_seq OWNER TO postgres;

--
-- TOC entry 5516 (class 0 OID 0)
-- Dependencies: 241
-- Name: payments_payment_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.payments_payment_id_seq OWNED BY public.payments.payment_id;


--
-- TOC entry 223 (class 1259 OID 17064)
-- Name: users; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.users (
    user_id integer NOT NULL,
    full_name character varying(100) NOT NULL,
    username character varying(50) NOT NULL,
    password_hash text NOT NULL,
    role character varying(10) NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    CONSTRAINT users_role_check CHECK (((role)::text = ANY ((ARRAY['owner'::character varying, 'cashier'::character varying, 'kitchen'::character varying])::text[])))
);


ALTER TABLE public.users OWNER TO postgres;

--
-- TOC entry 222 (class 1259 OID 17063)
-- Name: users_user_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

CREATE SEQUENCE public.users_user_id_seq
    AS integer
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


ALTER SEQUENCE public.users_user_id_seq OWNER TO postgres;

--
-- TOC entry 5517 (class 0 OID 0)
-- Dependencies: 222
-- Name: users_user_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: postgres
--

ALTER SEQUENCE public.users_user_id_seq OWNED BY public.users.user_id;


--
-- TOC entry 5049 (class 2604 OID 17155)
-- Name: addons addon_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.addons ALTER COLUMN addon_id SET DEFAULT nextval('public.addons_addon_id_seq'::regclass);


--
-- TOC entry 5074 (class 2604 OID 17406)
-- Name: audit_logs audit_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_logs ALTER COLUMN audit_id SET DEFAULT nextval('public.audit_logs_audit_id_seq'::regclass);


--
-- TOC entry 5072 (class 2604 OID 17383)
-- Name: cash_reports report_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.cash_reports ALTER COLUMN report_id SET DEFAULT nextval('public.cash_reports_report_id_seq'::regclass);


--
-- TOC entry 5042 (class 2604 OID 17086)
-- Name: categories category_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.categories ALTER COLUMN category_id SET DEFAULT nextval('public.categories_category_id_seq'::regclass);


--
-- TOC entry 5052 (class 2604 OID 17184)
-- Name: discounts discount_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.discounts ALTER COLUMN discount_id SET DEFAULT nextval('public.discounts_discount_id_seq'::regclass);


--
-- TOC entry 5070 (class 2604 OID 17364)
-- Name: expenses expense_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.expenses ALTER COLUMN expense_id SET DEFAULT nextval('public.expenses_expense_id_seq'::regclass);


--
-- TOC entry 5045 (class 2604 OID 17116)
-- Name: ingredients ingredient_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ingredients ALTER COLUMN ingredient_id SET DEFAULT nextval('public.ingredients_ingredient_id_seq'::regclass);


--
-- TOC entry 5068 (class 2604 OID 17332)
-- Name: inventory_logs log_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.inventory_logs ALTER COLUMN log_id SET DEFAULT nextval('public.inventory_logs_log_id_seq'::regclass);


--
-- TOC entry 5043 (class 2604 OID 17097)
-- Name: menu_items item_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.menu_items ALTER COLUMN item_id SET DEFAULT nextval('public.menu_items_item_id_seq'::regclass);


--
-- TOC entry 5062 (class 2604 OID 17278)
-- Name: order_item_addons order_item_addon_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_item_addons ALTER COLUMN order_item_addon_id SET DEFAULT nextval('public.order_item_addons_order_item_addon_id_seq'::regclass);


--
-- TOC entry 5060 (class 2604 OID 17253)
-- Name: order_items order_item_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_items ALTER COLUMN order_item_id SET DEFAULT nextval('public.order_items_order_item_id_seq'::regclass);


--
-- TOC entry 5054 (class 2604 OID 17206)
-- Name: orders order_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders ALTER COLUMN order_id SET DEFAULT nextval('public.orders_order_id_seq'::regclass);


--
-- TOC entry 5064 (class 2604 OID 17304)
-- Name: payments payment_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments ALTER COLUMN payment_id SET DEFAULT nextval('public.payments_payment_id_seq'::regclass);


--
-- TOC entry 5040 (class 2604 OID 17067)
-- Name: users user_id; Type: DEFAULT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users ALTER COLUMN user_id SET DEFAULT nextval('public.users_user_id_seq'::regclass);


--
-- TOC entry 5367 (class 0 OID 17152)
-- Dependencies: 232
-- Data for Name: addons; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.addons (addon_id, category_id, addon_name, price, ingredient_id, qty_used, is_available) FROM stdin;
1	1	Extra shot	30.00	1	18.000	t
2	1	Oat milk	40.00	3	150.000	t
3	1	Vanilla syrup	25.00	4	15.000	t
4	1	Whipped cream	25.00	\N	0.000	t
5	2	Oat milk	40.00	3	150.000	t
6	2	Whipped cream	25.00	\N	0.000	t
7	3	Warm up	0.00	\N	0.000	t
8	4	Extra rice	30.00	17	100.000	t
9	4	Extra sauce	15.00	\N	0.000	t
\.


--
-- TOC entry 5385 (class 0 OID 17403)
-- Dependencies: 250
-- Data for Name: audit_logs; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.audit_logs (audit_id, table_name, record_id, action, old_data, new_data, changed_by, db_user, changed_at) FROM stdin;
1	payments	3	INSERT	\N	{"method": "cash", "status": "paid", "paid_at": "2026-12-15T12:38:35.165108+08:00", "order_id": 301, "payment_id": 3, "amount_paid": 90.00, "change_given": 0.00, "provider_ref": null}	2	cashier_user	2026-12-15 12:38:35.165108+08
34	payments	36	INSERT	\N	{"method": "cash", "status": "paid", "paid_at": "2026-12-15T12:55:15.309289+08:00", "order_id": 334, "payment_id": 36, "amount_paid": 130.00, "change_given": 0.00, "provider_ref": null}	2	cashier_user	2026-12-15 12:55:15.309289+08
\.


--
-- TOC entry 5383 (class 0 OID 17380)
-- Dependencies: 248
-- Data for Name: cash_reports; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.cash_reports (report_id, user_id, report_date, expected_cash, actual_cash, created_at) FROM stdin;
1	2	2026-12-08	0.00	0.00	2026-12-08 21:30:00+08
2	3	2026-12-08	0.00	0.00	2026-12-08 21:30:00+08
3	2	2026-12-09	0.00	0.00	2026-12-09 21:30:00+08
4	3	2026-12-09	0.00	0.00	2026-12-09 21:30:00+08
5	2	2026-12-10	0.00	0.00	2026-12-10 21:30:00+08
6	3	2026-12-10	0.00	0.00	2026-12-10 21:30:00+08
7	2	2026-12-11	0.00	0.00	2026-12-11 21:30:00+08
8	3	2026-12-11	0.00	0.00	2026-12-11 21:30:00+08
9	2	2026-12-12	450.00	460.00	2026-12-12 21:30:00+08
10	3	2026-12-12	0.00	0.00	2026-12-12 21:30:00+08
11	2	2026-12-13	0.00	0.00	2026-12-13 21:30:00+08
12	3	2026-12-13	0.00	10.00	2026-12-13 21:30:00+08
13	2	2026-12-14	0.00	0.00	2026-12-14 21:30:00+08
14	3	2026-12-14	0.00	0.00	2026-12-14 21:30:00+08
\.


--
-- TOC entry 5360 (class 0 OID 17083)
-- Dependencies: 225
-- Data for Name: categories; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.categories (category_id, category_name) FROM stdin;
1	Coffee
2	Non-Coffee
3	Pastries
4	Meals
\.


--
-- TOC entry 5369 (class 0 OID 17181)
-- Dependencies: 234
-- Data for Name: discounts; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.discounts (discount_id, discount_name, discount_type, discount_value, is_active, created_by) FROM stdin;
1	Merienda Combo	percent	10.00	t	1
2	Rainy Day Special	fixed	20.00	t	1
\.


--
-- TOC entry 5381 (class 0 OID 17361)
-- Dependencies: 246
-- Data for Name: expenses; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.expenses (expense_id, user_id, category, description, amount, expense_date) FROM stdin;
1	1	Rent	Rent - Jan 2025	18000.00	2025-01-01
2	1	Utilities	Utilities - Jan 2025	6500.00	2025-01-01
3	1	Wages	Wages - Jan 2025	42000.00	2025-01-01
4	1	Supplies	Supplies - Jan 2025	5200.00	2025-01-01
5	1	Marketing	Marketing - Jan 2025	2500.00	2025-01-01
6	1	Rent	Rent - Feb 2025	18000.00	2025-02-01
7	1	Utilities	Utilities - Feb 2025	6500.00	2025-02-01
8	1	Wages	Wages - Feb 2025	42000.00	2025-02-01
9	1	Supplies	Supplies - Feb 2025	5200.00	2025-02-01
10	1	Marketing	Marketing - Feb 2025	2500.00	2025-02-01
11	1	Rent	Rent - Mar 2025	18000.00	2025-03-01
12	1	Utilities	Utilities - Mar 2025	6500.00	2025-03-01
13	1	Wages	Wages - Mar 2025	42000.00	2025-03-01
14	1	Supplies	Supplies - Mar 2025	5200.00	2025-03-01
15	1	Marketing	Marketing - Mar 2025	2500.00	2025-03-01
16	1	Rent	Rent - Apr 2025	18000.00	2025-04-01
17	1	Utilities	Utilities - Apr 2025	6500.00	2025-04-01
18	1	Wages	Wages - Apr 2025	42000.00	2025-04-01
19	1	Supplies	Supplies - Apr 2025	5200.00	2025-04-01
20	1	Marketing	Marketing - Apr 2025	2500.00	2025-04-01
21	1	Rent	Rent - May 2025	18000.00	2025-05-01
22	1	Utilities	Utilities - May 2025	6500.00	2025-05-01
23	1	Wages	Wages - May 2025	42000.00	2025-05-01
24	1	Supplies	Supplies - May 2025	5200.00	2025-05-01
25	1	Marketing	Marketing - May 2025	2500.00	2025-05-01
26	1	Rent	Rent - Jun 2025	18000.00	2025-06-01
27	1	Utilities	Utilities - Jun 2025	6500.00	2025-06-01
28	1	Wages	Wages - Jun 2025	42000.00	2025-06-01
29	1	Supplies	Supplies - Jun 2025	5200.00	2025-06-01
30	1	Marketing	Marketing - Jun 2025	2500.00	2025-06-01
31	1	Rent	Rent - Jul 2025	18000.00	2025-07-01
32	1	Utilities	Utilities - Jul 2025	6500.00	2025-07-01
33	1	Wages	Wages - Jul 2025	42000.00	2025-07-01
34	1	Supplies	Supplies - Jul 2025	5200.00	2025-07-01
35	1	Marketing	Marketing - Jul 2025	2500.00	2025-07-01
36	1	Rent	Rent - Aug 2025	18000.00	2025-08-01
37	1	Utilities	Utilities - Aug 2025	6500.00	2025-08-01
38	1	Wages	Wages - Aug 2025	42000.00	2025-08-01
39	1	Supplies	Supplies - Aug 2025	5200.00	2025-08-01
40	1	Marketing	Marketing - Aug 2025	2500.00	2025-08-01
41	1	Rent	Rent - Sep 2025	18000.00	2025-09-01
42	1	Utilities	Utilities - Sep 2025	6500.00	2025-09-01
43	1	Wages	Wages - Sep 2025	42000.00	2025-09-01
44	1	Supplies	Supplies - Sep 2025	5200.00	2025-09-01
45	1	Marketing	Marketing - Sep 2025	2500.00	2025-09-01
46	1	Rent	Rent - Oct 2025	18000.00	2025-10-01
47	1	Utilities	Utilities - Oct 2025	6500.00	2025-10-01
48	1	Wages	Wages - Oct 2025	42000.00	2025-10-01
49	1	Supplies	Supplies - Oct 2025	5200.00	2025-10-01
50	1	Marketing	Marketing - Oct 2025	2500.00	2025-10-01
51	1	Rent	Rent - Nov 2025	18000.00	2025-11-01
52	1	Utilities	Utilities - Nov 2025	6500.00	2025-11-01
53	1	Wages	Wages - Nov 2025	42000.00	2025-11-01
54	1	Supplies	Supplies - Nov 2025	5200.00	2025-11-01
55	1	Marketing	Marketing - Nov 2025	2500.00	2025-11-01
56	1	Rent	Rent - Dec 2025	18000.00	2025-12-01
57	1	Utilities	Utilities - Dec 2025	6500.00	2025-12-01
58	1	Wages	Wages - Dec 2025	42000.00	2025-12-01
59	1	Supplies	Supplies - Dec 2025	5200.00	2025-12-01
60	1	Marketing	Marketing - Dec 2025	2500.00	2025-12-01
61	1	Rent	Rent - Jan 2026	18000.00	2026-01-01
62	1	Utilities	Utilities - Jan 2026	6500.00	2026-01-01
63	1	Wages	Wages - Jan 2026	42000.00	2026-01-01
64	1	Supplies	Supplies - Jan 2026	5200.00	2026-01-01
65	1	Marketing	Marketing - Jan 2026	2500.00	2026-01-01
66	1	Rent	Rent - Feb 2026	18000.00	2026-02-01
67	1	Utilities	Utilities - Feb 2026	6500.00	2026-02-01
68	1	Wages	Wages - Feb 2026	42000.00	2026-02-01
69	1	Supplies	Supplies - Feb 2026	5200.00	2026-02-01
70	1	Marketing	Marketing - Feb 2026	2500.00	2026-02-01
71	1	Rent	Rent - Mar 2026	18000.00	2026-03-01
72	1	Utilities	Utilities - Mar 2026	6500.00	2026-03-01
73	1	Wages	Wages - Mar 2026	42000.00	2026-03-01
74	1	Supplies	Supplies - Mar 2026	5200.00	2026-03-01
75	1	Marketing	Marketing - Mar 2026	2500.00	2026-03-01
76	1	Rent	Rent - Apr 2026	18000.00	2026-04-01
77	1	Utilities	Utilities - Apr 2026	6500.00	2026-04-01
78	1	Wages	Wages - Apr 2026	42000.00	2026-04-01
79	1	Supplies	Supplies - Apr 2026	5200.00	2026-04-01
80	1	Marketing	Marketing - Apr 2026	2500.00	2026-04-01
81	1	Rent	Rent - May 2026	18000.00	2026-05-01
82	1	Utilities	Utilities - May 2026	6500.00	2026-05-01
83	1	Wages	Wages - May 2026	42000.00	2026-05-01
84	1	Supplies	Supplies - May 2026	5200.00	2026-05-01
85	1	Marketing	Marketing - May 2026	2500.00	2026-05-01
86	1	Rent	Rent - Jun 2026	18000.00	2026-06-01
87	1	Utilities	Utilities - Jun 2026	6500.00	2026-06-01
88	1	Wages	Wages - Jun 2026	42000.00	2026-06-01
89	1	Supplies	Supplies - Jun 2026	5200.00	2026-06-01
90	1	Marketing	Marketing - Jun 2026	2500.00	2026-06-01
91	1	Rent	Rent - Jul 2026	18000.00	2026-07-01
92	1	Utilities	Utilities - Jul 2026	6500.00	2026-07-01
93	1	Wages	Wages - Jul 2026	42000.00	2026-07-01
94	1	Supplies	Supplies - Jul 2026	5200.00	2026-07-01
95	1	Marketing	Marketing - Jul 2026	2500.00	2026-07-01
96	1	Rent	Rent - Aug 2026	18000.00	2026-08-01
97	1	Utilities	Utilities - Aug 2026	6500.00	2026-08-01
98	1	Wages	Wages - Aug 2026	42000.00	2026-08-01
99	1	Supplies	Supplies - Aug 2026	5200.00	2026-08-01
100	1	Marketing	Marketing - Aug 2026	2500.00	2026-08-01
101	1	Rent	Rent - Sep 2026	18000.00	2026-09-01
102	1	Utilities	Utilities - Sep 2026	6500.00	2026-09-01
103	1	Wages	Wages - Sep 2026	42000.00	2026-09-01
104	1	Supplies	Supplies - Sep 2026	5200.00	2026-09-01
105	1	Marketing	Marketing - Sep 2026	2500.00	2026-09-01
106	1	Rent	Rent - Oct 2026	18000.00	2026-10-01
107	1	Utilities	Utilities - Oct 2026	6500.00	2026-10-01
108	1	Wages	Wages - Oct 2026	42000.00	2026-10-01
109	1	Supplies	Supplies - Oct 2026	5200.00	2026-10-01
110	1	Marketing	Marketing - Oct 2026	2500.00	2026-10-01
111	1	Rent	Rent - Nov 2026	18000.00	2026-11-01
112	1	Utilities	Utilities - Nov 2026	6500.00	2026-11-01
113	1	Wages	Wages - Nov 2026	42000.00	2026-11-01
114	1	Supplies	Supplies - Nov 2026	5200.00	2026-11-01
115	1	Marketing	Marketing - Nov 2026	2500.00	2026-11-01
116	1	Rent	Rent - Dec 2026	18000.00	2026-12-01
117	1	Utilities	Utilities - Dec 2026	6500.00	2026-12-01
118	1	Wages	Wages - Dec 2026	42000.00	2026-12-01
119	1	Supplies	Supplies - Dec 2026	5200.00	2026-12-01
120	1	Marketing	Marketing - Dec 2026	2500.00	2026-12-01
\.


--
-- TOC entry 5364 (class 0 OID 17113)
-- Dependencies: 229
-- Data for Name: ingredients; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.ingredients (ingredient_id, ingredient_name, unit, stock_qty, reorder_level, cost_per_unit) FROM stdin;
4	Sugar syrup	ml	6000.00	800.00	0.0600
5	Caramel sauce	ml	4000.00	500.00	0.1200
6	Matcha powder	g	1500.00	200.00	2.5000
7	Chocolate powder	g	3000.00	400.00	0.4000
8	Tea concentrate	ml	10000.00	1500.00	0.0400
10	Muffin (ready)	pcs	100.00	25.00	22.0000
11	Cheesecake slice (ready)	pcs	60.00	15.00	45.0000
12	Chicken fillet	g	9000.00	1500.00	0.3500
13	Bread	pcs	150.00	40.00	6.0000
14	Pasta	g	8000.00	1200.00	0.1000
15	Tuna	g	4000.00	600.00	0.3000
16	Beef strips	g	8000.00	1200.00	0.5000
17	Rice	g	25000.00	3000.00	0.0400
3	Oat milk	ml	1400.00	1500.00	0.2000
9	Croissant (ready)	pcs	28.00	30.00	28.0000
2	Fresh milk	ml	29850.00	4000.00	0.0800
1	Espresso beans	g	7964.00	1000.00	0.8000
\.


--
-- TOC entry 5379 (class 0 OID 17329)
-- Dependencies: 244
-- Data for Name: inventory_logs; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.inventory_logs (log_id, ingredient_id, user_id, order_id, log_type, quantity, unit_cost, supplier, cause, expected_qty, actual_qty, created_at) FROM stdin;
1	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-12-14 12:11:01.051775+08
2	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-12-13 12:11:01.051775+08
3	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-12-12 12:11:01.051775+08
4	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-12-11 12:11:01.051775+08
5	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-12-10 12:11:01.051775+08
6	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-12-09 12:11:01.051775+08
7	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-12-08 12:11:01.051775+08
8	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-12-07 12:11:01.051775+08
9	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-12-06 12:11:01.051775+08
10	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-12-05 12:11:01.051775+08
11	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-12-04 12:11:01.051775+08
12	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-12-03 12:11:01.051775+08
13	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-12-02 12:11:01.051775+08
14	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-12-01 12:11:01.051775+08
15	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-11-30 12:11:01.051775+08
16	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-11-29 12:11:01.051775+08
17	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-11-28 12:11:01.051775+08
18	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-11-27 12:11:01.051775+08
19	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-11-26 12:11:01.051775+08
20	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-11-25 12:11:01.051775+08
21	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-11-24 12:11:01.051775+08
22	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-11-23 12:11:01.051775+08
23	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-11-22 12:11:01.051775+08
24	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-11-21 12:11:01.051775+08
25	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-11-20 12:11:01.051775+08
26	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-11-19 12:11:01.051775+08
27	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-11-18 12:11:01.051775+08
28	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-11-17 12:11:01.051775+08
29	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-11-16 12:11:01.051775+08
30	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-11-15 12:11:01.051775+08
31	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-11-14 12:11:01.051775+08
32	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-11-13 12:11:01.051775+08
33	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-11-12 12:11:01.051775+08
34	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-11-11 12:11:01.051775+08
35	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-11-10 12:11:01.051775+08
36	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-11-09 12:11:01.051775+08
37	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-11-08 12:11:01.051775+08
38	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-11-07 12:11:01.051775+08
39	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-11-06 12:11:01.051775+08
40	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-11-05 12:11:01.051775+08
41	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-11-04 12:11:01.051775+08
42	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-11-03 12:11:01.051775+08
43	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-11-02 12:11:01.051775+08
44	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-11-01 12:11:01.051775+08
45	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-10-31 12:11:01.051775+08
46	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-10-30 12:11:01.051775+08
47	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-10-29 12:11:01.051775+08
48	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-10-28 12:11:01.051775+08
49	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-10-27 12:11:01.051775+08
50	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-10-26 12:11:01.051775+08
51	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-10-25 12:11:01.051775+08
52	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-10-24 12:11:01.051775+08
53	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-10-23 12:11:01.051775+08
54	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-10-22 12:11:01.051775+08
55	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-10-21 12:11:01.051775+08
56	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-10-20 12:11:01.051775+08
57	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-10-19 12:11:01.051775+08
58	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-10-18 12:11:01.051775+08
59	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-10-17 12:11:01.051775+08
60	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-10-16 12:11:01.051775+08
61	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-10-15 12:11:01.051775+08
62	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-10-14 12:11:01.051775+08
63	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-10-13 12:11:01.051775+08
64	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-10-12 12:11:01.051775+08
65	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-10-11 12:11:01.051775+08
66	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-10-10 12:11:01.051775+08
67	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-10-09 12:11:01.051775+08
68	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-10-08 12:11:01.051775+08
69	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-10-07 12:11:01.051775+08
70	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-10-06 12:11:01.051775+08
71	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-10-05 12:11:01.051775+08
72	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-10-04 12:11:01.051775+08
73	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-10-03 12:11:01.051775+08
74	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-10-02 12:11:01.051775+08
75	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-10-01 12:11:01.051775+08
76	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-09-30 12:11:01.051775+08
77	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-09-29 12:11:01.051775+08
78	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-09-28 12:11:01.051775+08
79	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-09-27 12:11:01.051775+08
80	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-09-26 12:11:01.051775+08
81	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-09-25 12:11:01.051775+08
82	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-09-24 12:11:01.051775+08
83	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-09-23 12:11:01.051775+08
84	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-09-22 12:11:01.051775+08
85	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-09-21 12:11:01.051775+08
86	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-09-20 12:11:01.051775+08
87	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-09-19 12:11:01.051775+08
88	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-09-18 12:11:01.051775+08
89	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-09-17 12:11:01.051775+08
90	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-09-16 12:11:01.051775+08
91	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-09-15 12:11:01.051775+08
92	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-09-14 12:11:01.051775+08
93	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-09-13 12:11:01.051775+08
94	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-09-12 12:11:01.051775+08
95	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-09-11 12:11:01.051775+08
96	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-09-10 12:11:01.051775+08
97	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-09-09 12:11:01.051775+08
98	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-09-08 12:11:01.051775+08
99	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-09-07 12:11:01.051775+08
100	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-09-06 12:11:01.051775+08
101	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-09-05 12:11:01.051775+08
102	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-09-04 12:11:01.051775+08
103	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-09-03 12:11:01.051775+08
104	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-09-02 12:11:01.051775+08
105	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-09-01 12:11:01.051775+08
106	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-08-31 12:11:01.051775+08
107	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-08-30 12:11:01.051775+08
108	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-08-29 12:11:01.051775+08
109	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-08-28 12:11:01.051775+08
110	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-08-27 12:11:01.051775+08
111	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-08-26 12:11:01.051775+08
112	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-08-25 12:11:01.051775+08
113	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-08-24 12:11:01.051775+08
114	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-08-23 12:11:01.051775+08
115	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-08-22 12:11:01.051775+08
116	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-08-21 12:11:01.051775+08
117	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-08-20 12:11:01.051775+08
118	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-08-19 12:11:01.051775+08
119	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-08-18 12:11:01.051775+08
120	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-08-17 12:11:01.051775+08
121	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-08-16 12:11:01.051775+08
122	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-08-15 12:11:01.051775+08
123	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-08-14 12:11:01.051775+08
124	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-08-13 12:11:01.051775+08
125	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-08-12 12:11:01.051775+08
126	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-08-11 12:11:01.051775+08
127	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-08-10 12:11:01.051775+08
128	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-08-09 12:11:01.051775+08
129	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-08-08 12:11:01.051775+08
130	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-08-07 12:11:01.051775+08
131	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-08-06 12:11:01.051775+08
132	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-08-05 12:11:01.051775+08
133	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-08-04 12:11:01.051775+08
134	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-08-03 12:11:01.051775+08
135	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-08-02 12:11:01.051775+08
136	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-08-01 12:11:01.051775+08
137	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-07-31 12:11:01.051775+08
138	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-07-30 12:11:01.051775+08
139	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-07-29 12:11:01.051775+08
140	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-07-28 12:11:01.051775+08
141	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-07-27 12:11:01.051775+08
142	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-07-26 12:11:01.051775+08
143	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-07-25 12:11:01.051775+08
144	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-07-24 12:11:01.051775+08
145	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-07-23 12:11:01.051775+08
146	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-07-22 12:11:01.051775+08
147	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-07-21 12:11:01.051775+08
148	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-07-20 12:11:01.051775+08
149	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-07-19 12:11:01.051775+08
150	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-07-18 12:11:01.051775+08
151	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-07-17 12:11:01.051775+08
152	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-07-16 12:11:01.051775+08
153	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-07-15 12:11:01.051775+08
154	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-07-14 12:11:01.051775+08
155	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-07-13 12:11:01.051775+08
156	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-07-12 12:11:01.051775+08
157	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-07-11 12:11:01.051775+08
158	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-07-10 12:11:01.051775+08
159	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-07-09 12:11:01.051775+08
160	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-07-08 12:11:01.051775+08
161	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-07-07 12:11:01.051775+08
162	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-07-06 12:11:01.051775+08
163	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-07-05 12:11:01.051775+08
164	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-07-04 12:11:01.051775+08
165	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-07-03 12:11:01.051775+08
166	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-07-02 12:11:01.051775+08
167	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-07-01 12:11:01.051775+08
168	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-06-30 12:11:01.051775+08
169	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-06-29 12:11:01.051775+08
170	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-06-28 12:11:01.051775+08
171	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-06-27 12:11:01.051775+08
172	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-06-26 12:11:01.051775+08
173	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-06-25 12:11:01.051775+08
174	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-06-24 12:11:01.051775+08
175	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-06-23 12:11:01.051775+08
176	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-06-22 12:11:01.051775+08
177	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-06-21 12:11:01.051775+08
178	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-06-20 12:11:01.051775+08
179	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-06-19 12:11:01.051775+08
180	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-06-18 12:11:01.051775+08
181	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-06-17 12:11:01.051775+08
182	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-06-16 12:11:01.051775+08
183	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-06-15 12:11:01.051775+08
184	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-06-14 12:11:01.051775+08
185	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-06-13 12:11:01.051775+08
186	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-06-12 12:11:01.051775+08
187	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-06-11 12:11:01.051775+08
188	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-06-10 12:11:01.051775+08
189	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-06-09 12:11:01.051775+08
190	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-06-08 12:11:01.051775+08
191	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-06-07 12:11:01.051775+08
192	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-06-06 12:11:01.051775+08
193	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-06-05 12:11:01.051775+08
194	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-06-04 12:11:01.051775+08
195	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-06-03 12:11:01.051775+08
196	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-06-02 12:11:01.051775+08
197	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-06-01 12:11:01.051775+08
198	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-05-31 12:11:01.051775+08
199	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-05-30 12:11:01.051775+08
200	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-05-29 12:11:01.051775+08
201	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-05-28 12:11:01.051775+08
202	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-05-27 12:11:01.051775+08
203	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-05-26 12:11:01.051775+08
204	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-05-25 12:11:01.051775+08
205	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-05-24 12:11:01.051775+08
206	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-05-23 12:11:01.051775+08
207	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-05-22 12:11:01.051775+08
208	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-05-21 12:11:01.051775+08
209	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-05-20 12:11:01.051775+08
210	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-05-19 12:11:01.051775+08
211	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-05-18 12:11:01.051775+08
212	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-05-17 12:11:01.051775+08
213	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-05-16 12:11:01.051775+08
214	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-05-15 12:11:01.051775+08
215	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-05-14 12:11:01.051775+08
216	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-05-13 12:11:01.051775+08
217	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-05-12 12:11:01.051775+08
218	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-05-11 12:11:01.051775+08
219	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-05-10 12:11:01.051775+08
220	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-05-09 12:11:01.051775+08
221	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-05-08 12:11:01.051775+08
222	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-05-07 12:11:01.051775+08
223	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-05-06 12:11:01.051775+08
224	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-05-05 12:11:01.051775+08
225	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-05-04 12:11:01.051775+08
226	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-05-03 12:11:01.051775+08
227	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-05-02 12:11:01.051775+08
228	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-05-01 12:11:01.051775+08
229	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-04-30 12:11:01.051775+08
230	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-04-29 12:11:01.051775+08
231	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-04-28 12:11:01.051775+08
232	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-04-27 12:11:01.051775+08
233	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-04-26 12:11:01.051775+08
234	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-04-25 12:11:01.051775+08
235	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-04-24 12:11:01.051775+08
236	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-04-23 12:11:01.051775+08
237	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-04-22 12:11:01.051775+08
238	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-04-21 12:11:01.051775+08
239	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-04-20 12:11:01.051775+08
240	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-04-19 12:11:01.051775+08
241	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-04-18 12:11:01.051775+08
242	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-04-17 12:11:01.051775+08
243	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-04-16 12:11:01.051775+08
244	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-04-15 12:11:01.051775+08
245	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-04-14 12:11:01.051775+08
246	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-04-13 12:11:01.051775+08
247	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-04-12 12:11:01.051775+08
248	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-04-11 12:11:01.051775+08
249	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-04-10 12:11:01.051775+08
250	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-04-09 12:11:01.051775+08
251	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-04-08 12:11:01.051775+08
252	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-04-07 12:11:01.051775+08
253	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-04-06 12:11:01.051775+08
254	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-04-05 12:11:01.051775+08
255	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-04-04 12:11:01.051775+08
256	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-04-03 12:11:01.051775+08
257	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-04-02 12:11:01.051775+08
258	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-04-01 12:11:01.051775+08
259	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-03-31 12:11:01.051775+08
260	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-03-30 12:11:01.051775+08
261	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-03-29 12:11:01.051775+08
262	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-03-28 12:11:01.051775+08
263	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-03-27 12:11:01.051775+08
264	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-03-26 12:11:01.051775+08
265	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-03-25 12:11:01.051775+08
266	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-03-24 12:11:01.051775+08
267	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-03-23 12:11:01.051775+08
268	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-03-22 12:11:01.051775+08
269	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-03-21 12:11:01.051775+08
270	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-03-20 12:11:01.051775+08
271	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-03-19 12:11:01.051775+08
272	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-03-18 12:11:01.051775+08
273	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-03-17 12:11:01.051775+08
274	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-03-16 12:11:01.051775+08
275	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-03-15 12:11:01.051775+08
276	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-03-14 12:11:01.051775+08
277	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-03-13 12:11:01.051775+08
278	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-03-12 12:11:01.051775+08
279	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-03-11 12:11:01.051775+08
280	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-03-10 12:11:01.051775+08
281	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-03-09 12:11:01.051775+08
282	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-03-08 12:11:01.051775+08
283	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-03-07 12:11:01.051775+08
284	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-03-06 12:11:01.051775+08
285	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-03-05 12:11:01.051775+08
286	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-03-04 12:11:01.051775+08
287	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-03-03 12:11:01.051775+08
288	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-03-02 12:11:01.051775+08
289	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-03-01 12:11:01.051775+08
290	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-02-28 12:11:01.051775+08
291	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-02-27 12:11:01.051775+08
292	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-02-26 12:11:01.051775+08
293	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-02-25 12:11:01.051775+08
294	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-02-24 12:11:01.051775+08
295	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-02-23 12:11:01.051775+08
296	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-02-22 12:11:01.051775+08
297	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-02-21 12:11:01.051775+08
298	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-02-20 12:11:01.051775+08
299	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-02-19 12:11:01.051775+08
300	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-02-18 12:11:01.051775+08
301	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-02-17 12:11:01.051775+08
302	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-02-16 12:11:01.051775+08
303	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-02-15 12:11:01.051775+08
304	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-02-14 12:11:01.051775+08
305	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-02-13 12:11:01.051775+08
306	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-02-12 12:11:01.051775+08
307	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-02-11 12:11:01.051775+08
308	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-02-10 12:11:01.051775+08
309	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-02-09 12:11:01.051775+08
310	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-02-08 12:11:01.051775+08
311	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-02-07 12:11:01.051775+08
312	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-02-06 12:11:01.051775+08
313	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-02-05 12:11:01.051775+08
314	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-02-04 12:11:01.051775+08
315	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-02-03 12:11:01.051775+08
316	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-02-02 12:11:01.051775+08
317	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-02-01 12:11:01.051775+08
318	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-01-31 12:11:01.051775+08
319	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-01-30 12:11:01.051775+08
320	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-01-29 12:11:01.051775+08
321	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-01-28 12:11:01.051775+08
322	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-01-27 12:11:01.051775+08
323	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-01-26 12:11:01.051775+08
324	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-01-25 12:11:01.051775+08
325	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-01-24 12:11:01.051775+08
326	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-01-23 12:11:01.051775+08
327	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-01-22 12:11:01.051775+08
328	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-01-21 12:11:01.051775+08
329	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-01-20 12:11:01.051775+08
330	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-01-19 12:11:01.051775+08
331	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-01-18 12:11:01.051775+08
332	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-01-17 12:11:01.051775+08
333	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-01-16 12:11:01.051775+08
334	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-01-15 12:11:01.051775+08
335	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-01-14 12:11:01.051775+08
336	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-01-13 12:11:01.051775+08
337	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-01-12 12:11:01.051775+08
338	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-01-11 12:11:01.051775+08
339	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-01-10 12:11:01.051775+08
340	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-01-09 12:11:01.051775+08
341	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-01-08 12:11:01.051775+08
342	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-01-07 12:11:01.051775+08
343	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-01-06 12:11:01.051775+08
344	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-01-05 12:11:01.051775+08
345	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-01-04 12:11:01.051775+08
346	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-01-03 12:11:01.051775+08
347	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-01-02 12:11:01.051775+08
348	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-01-01 12:11:01.051775+08
349	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-12-31 12:11:01.051775+08
350	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-12-30 12:11:01.051775+08
351	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-12-29 12:11:01.051775+08
352	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-12-28 12:11:01.051775+08
353	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-12-27 12:11:01.051775+08
354	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-12-26 12:11:01.051775+08
355	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-12-25 12:11:01.051775+08
356	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-12-24 12:11:01.051775+08
357	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-12-23 12:11:01.051775+08
358	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-12-22 12:11:01.051775+08
359	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-12-21 12:11:01.051775+08
360	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-12-20 12:11:01.051775+08
361	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-12-19 12:11:01.051775+08
362	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-12-18 12:11:01.051775+08
363	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-12-17 12:11:01.051775+08
364	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-12-16 12:11:01.051775+08
365	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-12-15 12:11:01.051775+08
366	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-12-14 12:11:01.051775+08
367	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-12-13 12:11:01.051775+08
368	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-12-12 12:11:01.051775+08
369	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-12-11 12:11:01.051775+08
370	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-12-10 12:11:01.051775+08
371	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-12-09 12:11:01.051775+08
372	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-12-08 12:11:01.051775+08
373	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-12-07 12:11:01.051775+08
374	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-12-06 12:11:01.051775+08
375	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-12-05 12:11:01.051775+08
376	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-12-04 12:11:01.051775+08
377	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-12-03 12:11:01.051775+08
378	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-12-02 12:11:01.051775+08
379	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-12-01 12:11:01.051775+08
380	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-11-30 12:11:01.051775+08
381	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-11-29 12:11:01.051775+08
382	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-11-28 12:11:01.051775+08
383	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-11-27 12:11:01.051775+08
384	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-11-26 12:11:01.051775+08
385	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-11-25 12:11:01.051775+08
386	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-11-24 12:11:01.051775+08
387	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-11-23 12:11:01.051775+08
388	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-11-22 12:11:01.051775+08
389	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-11-21 12:11:01.051775+08
390	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-11-20 12:11:01.051775+08
391	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-11-19 12:11:01.051775+08
392	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-11-18 12:11:01.051775+08
393	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-11-17 12:11:01.051775+08
394	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-11-16 12:11:01.051775+08
395	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-11-15 12:11:01.051775+08
396	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-11-14 12:11:01.051775+08
397	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-11-13 12:11:01.051775+08
398	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-11-12 12:11:01.051775+08
399	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-11-11 12:11:01.051775+08
400	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-11-10 12:11:01.051775+08
401	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-11-09 12:11:01.051775+08
402	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-11-08 12:11:01.051775+08
403	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-11-07 12:11:01.051775+08
404	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-11-06 12:11:01.051775+08
405	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-11-05 12:11:01.051775+08
406	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-11-04 12:11:01.051775+08
407	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-11-03 12:11:01.051775+08
408	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-11-02 12:11:01.051775+08
409	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-11-01 12:11:01.051775+08
410	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-10-31 12:11:01.051775+08
411	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-10-30 12:11:01.051775+08
412	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-10-29 12:11:01.051775+08
413	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-10-28 12:11:01.051775+08
414	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-10-27 12:11:01.051775+08
415	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-10-26 12:11:01.051775+08
416	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-10-25 12:11:01.051775+08
417	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-10-24 12:11:01.051775+08
418	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-10-23 12:11:01.051775+08
419	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-10-22 12:11:01.051775+08
420	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-10-21 12:11:01.051775+08
421	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-10-20 12:11:01.051775+08
422	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-10-19 12:11:01.051775+08
423	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-10-18 12:11:01.051775+08
424	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-10-17 12:11:01.051775+08
425	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-10-16 12:11:01.051775+08
426	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-10-15 12:11:01.051775+08
427	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-10-14 12:11:01.051775+08
428	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-10-13 12:11:01.051775+08
429	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-10-12 12:11:01.051775+08
430	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-10-11 12:11:01.051775+08
431	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-10-10 12:11:01.051775+08
432	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-10-09 12:11:01.051775+08
433	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-10-08 12:11:01.051775+08
434	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-10-07 12:11:01.051775+08
435	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-10-06 12:11:01.051775+08
436	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-10-05 12:11:01.051775+08
437	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-10-04 12:11:01.051775+08
438	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-10-03 12:11:01.051775+08
439	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-10-02 12:11:01.051775+08
440	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-10-01 12:11:01.051775+08
441	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-09-30 12:11:01.051775+08
442	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-09-29 12:11:01.051775+08
443	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-09-28 12:11:01.051775+08
444	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-09-27 12:11:01.051775+08
445	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-09-26 12:11:01.051775+08
446	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-09-25 12:11:01.051775+08
447	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-09-24 12:11:01.051775+08
448	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-09-23 12:11:01.051775+08
449	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-09-22 12:11:01.051775+08
450	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-09-21 12:11:01.051775+08
451	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-09-20 12:11:01.051775+08
452	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-09-19 12:11:01.051775+08
453	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-09-18 12:11:01.051775+08
454	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-09-17 12:11:01.051775+08
455	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-09-16 12:11:01.051775+08
456	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-09-15 12:11:01.051775+08
457	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-09-14 12:11:01.051775+08
458	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-09-13 12:11:01.051775+08
459	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-09-12 12:11:01.051775+08
460	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-09-11 12:11:01.051775+08
461	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-09-10 12:11:01.051775+08
462	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-09-09 12:11:01.051775+08
463	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-09-08 12:11:01.051775+08
464	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-09-07 12:11:01.051775+08
465	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-09-06 12:11:01.051775+08
466	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-09-05 12:11:01.051775+08
467	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-09-04 12:11:01.051775+08
468	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-09-03 12:11:01.051775+08
469	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-09-02 12:11:01.051775+08
470	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-09-01 12:11:01.051775+08
471	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-08-31 12:11:01.051775+08
472	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-08-30 12:11:01.051775+08
473	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-08-29 12:11:01.051775+08
474	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-08-28 12:11:01.051775+08
475	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-08-27 12:11:01.051775+08
476	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-08-26 12:11:01.051775+08
477	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-08-25 12:11:01.051775+08
478	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-08-24 12:11:01.051775+08
479	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-08-23 12:11:01.051775+08
480	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-08-22 12:11:01.051775+08
481	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-08-21 12:11:01.051775+08
482	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-08-20 12:11:01.051775+08
483	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-08-19 12:11:01.051775+08
484	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-08-18 12:11:01.051775+08
485	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-08-17 12:11:01.051775+08
486	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-08-16 12:11:01.051775+08
487	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-08-15 12:11:01.051775+08
488	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-08-14 12:11:01.051775+08
489	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-08-13 12:11:01.051775+08
490	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-08-12 12:11:01.051775+08
491	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-08-11 12:11:01.051775+08
492	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-08-10 12:11:01.051775+08
493	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-08-09 12:11:01.051775+08
494	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-08-08 12:11:01.051775+08
495	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-08-07 12:11:01.051775+08
496	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-08-06 12:11:01.051775+08
497	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-08-05 12:11:01.051775+08
498	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-08-04 12:11:01.051775+08
499	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-08-03 12:11:01.051775+08
500	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-08-02 12:11:01.051775+08
501	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-08-01 12:11:01.051775+08
502	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-07-31 12:11:01.051775+08
503	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-07-30 12:11:01.051775+08
504	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-07-29 12:11:01.051775+08
505	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-07-28 12:11:01.051775+08
506	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-07-27 12:11:01.051775+08
507	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-07-26 12:11:01.051775+08
508	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-07-25 12:11:01.051775+08
509	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-07-24 12:11:01.051775+08
510	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-07-23 12:11:01.051775+08
511	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-07-22 12:11:01.051775+08
512	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-07-21 12:11:01.051775+08
513	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-07-20 12:11:01.051775+08
514	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-07-19 12:11:01.051775+08
515	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-07-18 12:11:01.051775+08
516	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-07-17 12:11:01.051775+08
517	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-07-16 12:11:01.051775+08
518	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-07-15 12:11:01.051775+08
519	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-07-14 12:11:01.051775+08
520	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-07-13 12:11:01.051775+08
521	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-07-12 12:11:01.051775+08
522	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-07-11 12:11:01.051775+08
523	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-07-10 12:11:01.051775+08
524	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-07-09 12:11:01.051775+08
525	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-07-08 12:11:01.051775+08
526	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-07-07 12:11:01.051775+08
527	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-07-06 12:11:01.051775+08
528	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-07-05 12:11:01.051775+08
529	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-07-04 12:11:01.051775+08
530	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-07-03 12:11:01.051775+08
531	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-07-02 12:11:01.051775+08
532	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-07-01 12:11:01.051775+08
533	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-06-30 12:11:01.051775+08
534	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-06-29 12:11:01.051775+08
535	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-06-28 12:11:01.051775+08
536	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-06-27 12:11:01.051775+08
537	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-06-26 12:11:01.051775+08
538	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-06-25 12:11:01.051775+08
539	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-06-24 12:11:01.051775+08
540	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-06-23 12:11:01.051775+08
541	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-06-22 12:11:01.051775+08
542	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-06-21 12:11:01.051775+08
543	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-06-20 12:11:01.051775+08
544	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-06-19 12:11:01.051775+08
545	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-06-18 12:11:01.051775+08
546	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-06-17 12:11:01.051775+08
547	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-06-16 12:11:01.051775+08
548	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-06-15 12:11:01.051775+08
549	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-06-14 12:11:01.051775+08
550	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-06-13 12:11:01.051775+08
551	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-06-12 12:11:01.051775+08
552	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-06-11 12:11:01.051775+08
553	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-06-10 12:11:01.051775+08
554	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-06-09 12:11:01.051775+08
555	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-06-08 12:11:01.051775+08
556	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-06-07 12:11:01.051775+08
557	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-06-06 12:11:01.051775+08
558	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-06-05 12:11:01.051775+08
559	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-06-04 12:11:01.051775+08
560	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-06-03 12:11:01.051775+08
561	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-06-02 12:11:01.051775+08
562	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-06-01 12:11:01.051775+08
563	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-05-31 12:11:01.051775+08
564	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-05-30 12:11:01.051775+08
565	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-05-29 12:11:01.051775+08
566	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-05-28 12:11:01.051775+08
567	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-05-27 12:11:01.051775+08
568	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-05-26 12:11:01.051775+08
569	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-05-25 12:11:01.051775+08
570	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-05-24 12:11:01.051775+08
571	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-05-23 12:11:01.051775+08
572	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-05-22 12:11:01.051775+08
573	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-05-21 12:11:01.051775+08
574	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-05-20 12:11:01.051775+08
575	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-05-19 12:11:01.051775+08
576	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-05-18 12:11:01.051775+08
577	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-05-17 12:11:01.051775+08
578	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-05-16 12:11:01.051775+08
579	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-05-15 12:11:01.051775+08
580	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-05-14 12:11:01.051775+08
581	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-05-13 12:11:01.051775+08
582	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-05-12 12:11:01.051775+08
583	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-05-11 12:11:01.051775+08
584	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-05-10 12:11:01.051775+08
585	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-05-09 12:11:01.051775+08
586	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-05-08 12:11:01.051775+08
587	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-05-07 12:11:01.051775+08
588	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-05-06 12:11:01.051775+08
589	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-05-05 12:11:01.051775+08
590	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-05-04 12:11:01.051775+08
591	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-05-03 12:11:01.051775+08
592	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-05-02 12:11:01.051775+08
593	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-05-01 12:11:01.051775+08
594	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-04-30 12:11:01.051775+08
595	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-04-29 12:11:01.051775+08
596	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-04-28 12:11:01.051775+08
597	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-04-27 12:11:01.051775+08
598	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-04-26 12:11:01.051775+08
599	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-04-25 12:11:01.051775+08
600	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-04-24 12:11:01.051775+08
601	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-04-23 12:11:01.051775+08
602	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-04-22 12:11:01.051775+08
603	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-04-21 12:11:01.051775+08
604	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-04-20 12:11:01.051775+08
605	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-04-19 12:11:01.051775+08
606	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-04-18 12:11:01.051775+08
607	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-04-17 12:11:01.051775+08
608	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-04-16 12:11:01.051775+08
609	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-04-15 12:11:01.051775+08
610	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-04-14 12:11:01.051775+08
611	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-04-13 12:11:01.051775+08
612	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-04-12 12:11:01.051775+08
613	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-04-11 12:11:01.051775+08
614	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-04-10 12:11:01.051775+08
615	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-04-09 12:11:01.051775+08
616	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-04-08 12:11:01.051775+08
617	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-04-07 12:11:01.051775+08
618	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-04-06 12:11:01.051775+08
619	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-04-05 12:11:01.051775+08
620	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-04-04 12:11:01.051775+08
621	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-04-03 12:11:01.051775+08
622	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-04-02 12:11:01.051775+08
623	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-04-01 12:11:01.051775+08
624	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-03-31 12:11:01.051775+08
625	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-03-30 12:11:01.051775+08
626	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-03-29 12:11:01.051775+08
627	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-03-28 12:11:01.051775+08
628	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-03-27 12:11:01.051775+08
629	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-03-26 12:11:01.051775+08
630	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-03-25 12:11:01.051775+08
631	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-03-24 12:11:01.051775+08
632	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-03-23 12:11:01.051775+08
633	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-03-22 12:11:01.051775+08
634	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-03-21 12:11:01.051775+08
635	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-03-20 12:11:01.051775+08
636	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-03-19 12:11:01.051775+08
637	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-03-18 12:11:01.051775+08
638	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-03-17 12:11:01.051775+08
639	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-03-16 12:11:01.051775+08
640	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-03-15 12:11:01.051775+08
641	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-03-14 12:11:01.051775+08
642	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-03-13 12:11:01.051775+08
643	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-03-12 12:11:01.051775+08
644	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-03-11 12:11:01.051775+08
645	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-03-10 12:11:01.051775+08
646	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-03-09 12:11:01.051775+08
647	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-03-08 12:11:01.051775+08
648	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-03-07 12:11:01.051775+08
649	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-03-06 12:11:01.051775+08
650	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-03-05 12:11:01.051775+08
651	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-03-04 12:11:01.051775+08
652	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-03-03 12:11:01.051775+08
653	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-03-02 12:11:01.051775+08
654	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-03-01 12:11:01.051775+08
655	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-02-28 12:11:01.051775+08
656	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-02-27 12:11:01.051775+08
657	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-02-26 12:11:01.051775+08
658	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-02-25 12:11:01.051775+08
659	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-02-24 12:11:01.051775+08
660	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-02-23 12:11:01.051775+08
661	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-02-22 12:11:01.051775+08
662	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-02-21 12:11:01.051775+08
663	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-02-20 12:11:01.051775+08
664	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-02-19 12:11:01.051775+08
665	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-02-18 12:11:01.051775+08
666	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-02-17 12:11:01.051775+08
667	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-02-16 12:11:01.051775+08
668	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-02-15 12:11:01.051775+08
669	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-02-14 12:11:01.051775+08
670	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-02-13 12:11:01.051775+08
671	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-02-12 12:11:01.051775+08
672	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-02-11 12:11:01.051775+08
673	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-02-10 12:11:01.051775+08
674	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-02-09 12:11:01.051775+08
675	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-02-08 12:11:01.051775+08
676	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-02-07 12:11:01.051775+08
677	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-02-06 12:11:01.051775+08
678	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-02-05 12:11:01.051775+08
679	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-02-04 12:11:01.051775+08
680	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-02-03 12:11:01.051775+08
681	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-02-02 12:11:01.051775+08
682	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-02-01 12:11:01.051775+08
683	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-01-31 12:11:01.051775+08
684	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-01-30 12:11:01.051775+08
685	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-01-29 12:11:01.051775+08
686	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-01-28 12:11:01.051775+08
687	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-01-27 12:11:01.051775+08
688	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-01-26 12:11:01.051775+08
689	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-01-25 12:11:01.051775+08
690	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-01-24 12:11:01.051775+08
691	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-01-23 12:11:01.051775+08
692	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-01-22 12:11:01.051775+08
693	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-01-21 12:11:01.051775+08
694	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-01-20 12:11:01.051775+08
695	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-01-19 12:11:01.051775+08
696	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-01-18 12:11:01.051775+08
697	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-01-17 12:11:01.051775+08
698	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-01-16 12:11:01.051775+08
699	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-01-15 12:11:01.051775+08
700	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-01-14 12:11:01.051775+08
701	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-01-13 12:11:01.051775+08
702	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-01-12 12:11:01.051775+08
703	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-01-11 12:11:01.051775+08
704	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-01-10 12:11:01.051775+08
705	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-01-09 12:11:01.051775+08
706	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-01-08 12:11:01.051775+08
707	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-01-07 12:11:01.051775+08
708	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-01-06 12:11:01.051775+08
709	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-01-05 12:11:01.051775+08
710	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-01-04 12:11:01.051775+08
711	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-01-03 12:11:01.051775+08
712	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-01-02 12:11:01.051775+08
713	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-01-01 12:11:01.051775+08
714	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2024-12-31 12:11:01.051775+08
715	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2024-12-30 12:11:01.051775+08
716	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2024-12-29 12:11:01.051775+08
717	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2024-12-28 12:11:01.051775+08
718	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2024-12-27 12:11:01.051775+08
719	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2024-12-26 12:11:01.051775+08
720	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2024-12-25 12:11:01.051775+08
721	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2024-12-24 12:11:01.051775+08
722	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2024-12-23 12:11:01.051775+08
723	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2024-12-22 12:11:01.051775+08
724	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2024-12-21 12:11:01.051775+08
725	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2024-12-20 12:11:01.051775+08
726	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2024-12-19 12:11:01.051775+08
727	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2024-12-18 12:11:01.051775+08
728	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2024-12-17 12:11:01.051775+08
729	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2024-12-16 12:11:01.051775+08
730	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-12-15 12:11:01.051775+08
731	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-12-14 12:11:01.051775+08
732	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-12-13 12:11:01.051775+08
733	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-12-12 12:11:01.051775+08
734	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-12-11 12:11:01.051775+08
735	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-12-10 12:11:01.051775+08
736	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-12-09 12:11:01.051775+08
737	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-12-08 12:11:01.051775+08
738	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-12-07 12:11:01.051775+08
739	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-12-06 12:11:01.051775+08
740	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-12-05 12:11:01.051775+08
741	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-12-04 12:11:01.051775+08
742	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-12-03 12:11:01.051775+08
743	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-12-02 12:11:01.051775+08
744	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-12-01 12:11:01.051775+08
745	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-11-30 12:11:01.051775+08
746	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-11-29 12:11:01.051775+08
747	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-11-28 12:11:01.051775+08
748	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-11-27 12:11:01.051775+08
749	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-11-26 12:11:01.051775+08
750	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-11-25 12:11:01.051775+08
751	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-11-24 12:11:01.051775+08
752	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-11-23 12:11:01.051775+08
753	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-11-22 12:11:01.051775+08
754	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-11-21 12:11:01.051775+08
755	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-11-20 12:11:01.051775+08
756	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-11-19 12:11:01.051775+08
757	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-11-18 12:11:01.051775+08
758	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-11-17 12:11:01.051775+08
759	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-11-16 12:11:01.051775+08
760	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-11-15 12:11:01.051775+08
761	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-11-14 12:11:01.051775+08
762	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-11-13 12:11:01.051775+08
763	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-11-12 12:11:01.051775+08
764	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-11-11 12:11:01.051775+08
765	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-11-10 12:11:01.051775+08
766	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-11-09 12:11:01.051775+08
767	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-11-08 12:11:01.051775+08
768	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-11-07 12:11:01.051775+08
769	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-11-06 12:11:01.051775+08
770	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-11-05 12:11:01.051775+08
771	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-11-04 12:11:01.051775+08
772	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-11-03 12:11:01.051775+08
773	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-11-02 12:11:01.051775+08
774	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-11-01 12:11:01.051775+08
775	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-10-31 12:11:01.051775+08
776	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-10-30 12:11:01.051775+08
777	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-10-29 12:11:01.051775+08
778	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-10-28 12:11:01.051775+08
779	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-10-27 12:11:01.051775+08
780	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-10-26 12:11:01.051775+08
781	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-10-25 12:11:01.051775+08
782	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-10-24 12:11:01.051775+08
783	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-10-23 12:11:01.051775+08
784	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-10-22 12:11:01.051775+08
785	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-10-21 12:11:01.051775+08
786	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-10-20 12:11:01.051775+08
787	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-10-19 12:11:01.051775+08
788	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-10-18 12:11:01.051775+08
789	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-10-17 12:11:01.051775+08
790	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-10-16 12:11:01.051775+08
791	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-10-15 12:11:01.051775+08
792	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-10-14 12:11:01.051775+08
793	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-10-13 12:11:01.051775+08
794	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-10-12 12:11:01.051775+08
795	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-10-11 12:11:01.051775+08
796	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-10-10 12:11:01.051775+08
797	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-10-09 12:11:01.051775+08
798	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-10-08 12:11:01.051775+08
799	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-10-07 12:11:01.051775+08
800	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-10-06 12:11:01.051775+08
801	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-10-05 12:11:01.051775+08
802	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-10-04 12:11:01.051775+08
803	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-10-03 12:11:01.051775+08
804	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-10-02 12:11:01.051775+08
805	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-10-01 12:11:01.051775+08
806	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-09-30 12:11:01.051775+08
807	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-09-29 12:11:01.051775+08
808	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-09-28 12:11:01.051775+08
809	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-09-27 12:11:01.051775+08
810	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-09-26 12:11:01.051775+08
811	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-09-25 12:11:01.051775+08
812	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-09-24 12:11:01.051775+08
813	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-09-23 12:11:01.051775+08
814	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-09-22 12:11:01.051775+08
815	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-09-21 12:11:01.051775+08
816	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-09-20 12:11:01.051775+08
817	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-09-19 12:11:01.051775+08
818	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-09-18 12:11:01.051775+08
819	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-09-17 12:11:01.051775+08
820	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-09-16 12:11:01.051775+08
821	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-09-15 12:11:01.051775+08
822	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-09-14 12:11:01.051775+08
823	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-09-13 12:11:01.051775+08
824	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-09-12 12:11:01.051775+08
825	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-09-11 12:11:01.051775+08
826	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-09-10 12:11:01.051775+08
827	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-09-09 12:11:01.051775+08
828	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-09-08 12:11:01.051775+08
829	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-09-07 12:11:01.051775+08
830	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-09-06 12:11:01.051775+08
831	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-09-05 12:11:01.051775+08
832	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-09-04 12:11:01.051775+08
833	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-09-03 12:11:01.051775+08
834	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-09-02 12:11:01.051775+08
835	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-09-01 12:11:01.051775+08
836	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-08-31 12:11:01.051775+08
837	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-08-30 12:11:01.051775+08
838	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-08-29 12:11:01.051775+08
839	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-08-28 12:11:01.051775+08
840	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-08-27 12:11:01.051775+08
841	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-08-26 12:11:01.051775+08
842	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-08-25 12:11:01.051775+08
843	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-08-24 12:11:01.051775+08
844	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-08-23 12:11:01.051775+08
845	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-08-22 12:11:01.051775+08
846	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-08-21 12:11:01.051775+08
847	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-08-20 12:11:01.051775+08
848	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-08-19 12:11:01.051775+08
849	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-08-18 12:11:01.051775+08
850	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-08-17 12:11:01.051775+08
851	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-08-16 12:11:01.051775+08
852	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-08-15 12:11:01.051775+08
853	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-08-14 12:11:01.051775+08
854	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-08-13 12:11:01.051775+08
855	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-08-12 12:11:01.051775+08
856	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-08-11 12:11:01.051775+08
857	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-08-10 12:11:01.051775+08
858	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-08-09 12:11:01.051775+08
859	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-08-08 12:11:01.051775+08
860	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-08-07 12:11:01.051775+08
861	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-08-06 12:11:01.051775+08
862	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-08-05 12:11:01.051775+08
863	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-08-04 12:11:01.051775+08
864	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-08-03 12:11:01.051775+08
865	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-08-02 12:11:01.051775+08
866	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-08-01 12:11:01.051775+08
867	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-07-31 12:11:01.051775+08
868	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-07-30 12:11:01.051775+08
869	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-07-29 12:11:01.051775+08
870	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-07-28 12:11:01.051775+08
871	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-07-27 12:11:01.051775+08
872	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-07-26 12:11:01.051775+08
873	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-07-25 12:11:01.051775+08
874	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-07-24 12:11:01.051775+08
875	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-07-23 12:11:01.051775+08
876	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-07-22 12:11:01.051775+08
877	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-07-21 12:11:01.051775+08
878	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-07-20 12:11:01.051775+08
879	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-07-19 12:11:01.051775+08
880	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-07-18 12:11:01.051775+08
881	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-07-17 12:11:01.051775+08
882	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-07-16 12:11:01.051775+08
883	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-07-15 12:11:01.051775+08
884	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-07-14 12:11:01.051775+08
885	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-07-13 12:11:01.051775+08
886	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-07-12 12:11:01.051775+08
887	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-07-11 12:11:01.051775+08
888	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-07-10 12:11:01.051775+08
889	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-07-09 12:11:01.051775+08
890	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-07-08 12:11:01.051775+08
891	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-07-07 12:11:01.051775+08
892	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-07-06 12:11:01.051775+08
893	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-07-05 12:11:01.051775+08
894	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-07-04 12:11:01.051775+08
895	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-07-03 12:11:01.051775+08
896	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-07-02 12:11:01.051775+08
897	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-07-01 12:11:01.051775+08
898	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-06-30 12:11:01.051775+08
899	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-06-29 12:11:01.051775+08
900	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-06-28 12:11:01.051775+08
901	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-06-27 12:11:01.051775+08
902	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-06-26 12:11:01.051775+08
903	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-06-25 12:11:01.051775+08
904	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-06-24 12:11:01.051775+08
905	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-06-23 12:11:01.051775+08
906	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-06-22 12:11:01.051775+08
907	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-06-21 12:11:01.051775+08
908	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-06-20 12:11:01.051775+08
909	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-06-19 12:11:01.051775+08
910	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-06-18 12:11:01.051775+08
911	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-06-17 12:11:01.051775+08
912	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-06-16 12:11:01.051775+08
913	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-06-15 12:11:01.051775+08
914	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-06-14 12:11:01.051775+08
915	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-06-13 12:11:01.051775+08
916	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-06-12 12:11:01.051775+08
917	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-06-11 12:11:01.051775+08
918	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-06-10 12:11:01.051775+08
919	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-06-09 12:11:01.051775+08
920	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-06-08 12:11:01.051775+08
921	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-06-07 12:11:01.051775+08
922	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-06-06 12:11:01.051775+08
923	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-06-05 12:11:01.051775+08
924	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-06-04 12:11:01.051775+08
925	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-06-03 12:11:01.051775+08
926	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-06-02 12:11:01.051775+08
927	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-06-01 12:11:01.051775+08
928	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-05-31 12:11:01.051775+08
929	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-05-30 12:11:01.051775+08
930	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-05-29 12:11:01.051775+08
931	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-05-28 12:11:01.051775+08
932	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-05-27 12:11:01.051775+08
933	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-05-26 12:11:01.051775+08
934	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-05-25 12:11:01.051775+08
935	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-05-24 12:11:01.051775+08
936	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-05-23 12:11:01.051775+08
937	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-05-22 12:11:01.051775+08
938	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-05-21 12:11:01.051775+08
939	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-05-20 12:11:01.051775+08
940	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-05-19 12:11:01.051775+08
941	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-05-18 12:11:01.051775+08
942	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-05-17 12:11:01.051775+08
943	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-05-16 12:11:01.051775+08
944	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-05-15 12:11:01.051775+08
945	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-05-14 12:11:01.051775+08
946	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-05-13 12:11:01.051775+08
947	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-05-12 12:11:01.051775+08
948	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-05-11 12:11:01.051775+08
949	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-05-10 12:11:01.051775+08
950	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-05-09 12:11:01.051775+08
951	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-05-08 12:11:01.051775+08
952	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-05-07 12:11:01.051775+08
953	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-05-06 12:11:01.051775+08
954	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-05-05 12:11:01.051775+08
955	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-05-04 12:11:01.051775+08
956	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-05-03 12:11:01.051775+08
957	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-05-02 12:11:01.051775+08
958	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-05-01 12:11:01.051775+08
959	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-04-30 12:11:01.051775+08
960	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-04-29 12:11:01.051775+08
961	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-04-28 12:11:01.051775+08
962	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-04-27 12:11:01.051775+08
963	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-04-26 12:11:01.051775+08
964	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-04-25 12:11:01.051775+08
965	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-04-24 12:11:01.051775+08
966	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-04-23 12:11:01.051775+08
967	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-04-22 12:11:01.051775+08
968	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-04-21 12:11:01.051775+08
969	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-04-20 12:11:01.051775+08
970	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-04-19 12:11:01.051775+08
971	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-04-18 12:11:01.051775+08
972	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-04-17 12:11:01.051775+08
973	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-04-16 12:11:01.051775+08
974	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-04-15 12:11:01.051775+08
975	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-04-14 12:11:01.051775+08
976	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-04-13 12:11:01.051775+08
977	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-04-12 12:11:01.051775+08
978	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-04-11 12:11:01.051775+08
979	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-04-10 12:11:01.051775+08
980	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-04-09 12:11:01.051775+08
981	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-04-08 12:11:01.051775+08
982	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-04-07 12:11:01.051775+08
983	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-04-06 12:11:01.051775+08
984	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-04-05 12:11:01.051775+08
985	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-04-04 12:11:01.051775+08
986	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-04-03 12:11:01.051775+08
987	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-04-02 12:11:01.051775+08
988	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-04-01 12:11:01.051775+08
989	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-03-31 12:11:01.051775+08
990	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-03-30 12:11:01.051775+08
991	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-03-29 12:11:01.051775+08
992	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-03-28 12:11:01.051775+08
993	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-03-27 12:11:01.051775+08
994	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-03-26 12:11:01.051775+08
995	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-03-25 12:11:01.051775+08
996	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-03-24 12:11:01.051775+08
997	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-03-23 12:11:01.051775+08
998	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-03-22 12:11:01.051775+08
999	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-03-21 12:11:01.051775+08
1000	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-03-20 12:11:01.051775+08
1001	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-03-19 12:11:01.051775+08
1002	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-03-18 12:11:01.051775+08
1003	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-03-17 12:11:01.051775+08
1004	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-03-16 12:11:01.051775+08
1005	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-03-15 12:11:01.051775+08
1006	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-03-14 12:11:01.051775+08
1007	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-03-13 12:11:01.051775+08
1008	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-03-12 12:11:01.051775+08
1009	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-03-11 12:11:01.051775+08
1010	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-03-10 12:11:01.051775+08
1011	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-03-09 12:11:01.051775+08
1012	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-03-08 12:11:01.051775+08
1013	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-03-07 12:11:01.051775+08
1014	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-03-06 12:11:01.051775+08
1015	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-03-05 12:11:01.051775+08
1016	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-03-04 12:11:01.051775+08
1017	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-03-03 12:11:01.051775+08
1018	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-03-02 12:11:01.051775+08
1019	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-03-01 12:11:01.051775+08
1020	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-02-28 12:11:01.051775+08
1021	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-02-27 12:11:01.051775+08
1022	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-02-26 12:11:01.051775+08
1023	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-02-25 12:11:01.051775+08
1024	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-02-24 12:11:01.051775+08
1025	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-02-23 12:11:01.051775+08
1026	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-02-22 12:11:01.051775+08
1027	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-02-21 12:11:01.051775+08
1028	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-02-20 12:11:01.051775+08
1029	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-02-19 12:11:01.051775+08
1030	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-02-18 12:11:01.051775+08
1031	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-02-17 12:11:01.051775+08
1032	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-02-16 12:11:01.051775+08
1033	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-02-15 12:11:01.051775+08
1034	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-02-14 12:11:01.051775+08
1035	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-02-13 12:11:01.051775+08
1036	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-02-12 12:11:01.051775+08
1037	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-02-11 12:11:01.051775+08
1038	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-02-10 12:11:01.051775+08
1039	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-02-09 12:11:01.051775+08
1040	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-02-08 12:11:01.051775+08
1041	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-02-07 12:11:01.051775+08
1042	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-02-06 12:11:01.051775+08
1043	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-02-05 12:11:01.051775+08
1044	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-02-04 12:11:01.051775+08
1045	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-02-03 12:11:01.051775+08
1046	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-02-02 12:11:01.051775+08
1047	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-02-01 12:11:01.051775+08
1048	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-01-31 12:11:01.051775+08
1049	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-01-30 12:11:01.051775+08
1050	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-01-29 12:11:01.051775+08
1051	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-01-28 12:11:01.051775+08
1052	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-01-27 12:11:01.051775+08
1053	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-01-26 12:11:01.051775+08
1054	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-01-25 12:11:01.051775+08
1055	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-01-24 12:11:01.051775+08
1056	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-01-23 12:11:01.051775+08
1057	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-01-22 12:11:01.051775+08
1058	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-01-21 12:11:01.051775+08
1059	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-01-20 12:11:01.051775+08
1060	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-01-19 12:11:01.051775+08
1061	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-01-18 12:11:01.051775+08
1062	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-01-17 12:11:01.051775+08
1063	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-01-16 12:11:01.051775+08
1064	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-01-15 12:11:01.051775+08
1065	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-01-14 12:11:01.051775+08
1066	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-01-13 12:11:01.051775+08
1067	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-01-12 12:11:01.051775+08
1068	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-01-11 12:11:01.051775+08
1069	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-01-10 12:11:01.051775+08
1070	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-01-09 12:11:01.051775+08
1071	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-01-08 12:11:01.051775+08
1072	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-01-07 12:11:01.051775+08
1073	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-01-06 12:11:01.051775+08
1074	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-01-05 12:11:01.051775+08
1075	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-01-04 12:11:01.051775+08
1076	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-01-03 12:11:01.051775+08
1077	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-01-02 12:11:01.051775+08
1078	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-01-01 12:11:01.051775+08
1079	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-12-31 12:11:01.051775+08
1080	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-12-30 12:11:01.051775+08
1081	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-12-29 12:11:01.051775+08
1082	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-12-28 12:11:01.051775+08
1083	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-12-27 12:11:01.051775+08
1084	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-12-26 12:11:01.051775+08
1085	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-12-25 12:11:01.051775+08
1086	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-12-24 12:11:01.051775+08
1087	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-12-23 12:11:01.051775+08
1088	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-12-22 12:11:01.051775+08
1089	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-12-21 12:11:01.051775+08
1090	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-12-20 12:11:01.051775+08
1091	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-12-19 12:11:01.051775+08
1092	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-12-18 12:11:01.051775+08
1093	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-12-17 12:11:01.051775+08
1094	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-12-16 12:11:01.051775+08
1095	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-12-15 12:11:01.051775+08
1096	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-12-14 12:11:01.051775+08
1097	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-12-13 12:11:01.051775+08
1098	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-12-12 12:11:01.051775+08
1099	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-12-11 12:11:01.051775+08
1100	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-12-10 12:11:01.051775+08
1101	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-12-09 12:11:01.051775+08
1102	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-12-08 12:11:01.051775+08
1103	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-12-07 12:11:01.051775+08
1104	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-12-06 12:11:01.051775+08
1105	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-12-05 12:11:01.051775+08
1106	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-12-04 12:11:01.051775+08
1107	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-12-03 12:11:01.051775+08
1108	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-12-02 12:11:01.051775+08
1109	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-12-01 12:11:01.051775+08
1110	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-11-30 12:11:01.051775+08
1111	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-11-29 12:11:01.051775+08
1112	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-11-28 12:11:01.051775+08
1113	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-11-27 12:11:01.051775+08
1114	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-11-26 12:11:01.051775+08
1115	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-11-25 12:11:01.051775+08
1116	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-11-24 12:11:01.051775+08
1117	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-11-23 12:11:01.051775+08
1118	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-11-22 12:11:01.051775+08
1119	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-11-21 12:11:01.051775+08
1120	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-11-20 12:11:01.051775+08
1121	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-11-19 12:11:01.051775+08
1122	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-11-18 12:11:01.051775+08
1123	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-11-17 12:11:01.051775+08
1124	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-11-16 12:11:01.051775+08
1125	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-11-15 12:11:01.051775+08
1126	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-11-14 12:11:01.051775+08
1127	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-11-13 12:11:01.051775+08
1128	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-11-12 12:11:01.051775+08
1129	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-11-11 12:11:01.051775+08
1130	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-11-10 12:11:01.051775+08
1131	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-11-09 12:11:01.051775+08
1132	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-11-08 12:11:01.051775+08
1133	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-11-07 12:11:01.051775+08
1134	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-11-06 12:11:01.051775+08
1135	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-11-05 12:11:01.051775+08
1136	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-11-04 12:11:01.051775+08
1137	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-11-03 12:11:01.051775+08
1138	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-11-02 12:11:01.051775+08
1139	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-11-01 12:11:01.051775+08
1140	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-10-31 12:11:01.051775+08
1141	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-10-30 12:11:01.051775+08
1142	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-10-29 12:11:01.051775+08
1143	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-10-28 12:11:01.051775+08
1144	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-10-27 12:11:01.051775+08
1145	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-10-26 12:11:01.051775+08
1146	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-10-25 12:11:01.051775+08
1147	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-10-24 12:11:01.051775+08
1148	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-10-23 12:11:01.051775+08
1149	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-10-22 12:11:01.051775+08
1150	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-10-21 12:11:01.051775+08
1151	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-10-20 12:11:01.051775+08
1152	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-10-19 12:11:01.051775+08
1153	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-10-18 12:11:01.051775+08
1154	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-10-17 12:11:01.051775+08
1155	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-10-16 12:11:01.051775+08
1156	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-10-15 12:11:01.051775+08
1157	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-10-14 12:11:01.051775+08
1158	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-10-13 12:11:01.051775+08
1159	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-10-12 12:11:01.051775+08
1160	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-10-11 12:11:01.051775+08
1161	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-10-10 12:11:01.051775+08
1162	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-10-09 12:11:01.051775+08
1163	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-10-08 12:11:01.051775+08
1164	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-10-07 12:11:01.051775+08
1165	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-10-06 12:11:01.051775+08
1166	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-10-05 12:11:01.051775+08
1167	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-10-04 12:11:01.051775+08
1168	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-10-03 12:11:01.051775+08
1169	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-10-02 12:11:01.051775+08
1170	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-10-01 12:11:01.051775+08
1171	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-09-30 12:11:01.051775+08
1172	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-09-29 12:11:01.051775+08
1173	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-09-28 12:11:01.051775+08
1174	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-09-27 12:11:01.051775+08
1175	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-09-26 12:11:01.051775+08
1176	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-09-25 12:11:01.051775+08
1177	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-09-24 12:11:01.051775+08
1178	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-09-23 12:11:01.051775+08
1179	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-09-22 12:11:01.051775+08
1180	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-09-21 12:11:01.051775+08
1181	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-09-20 12:11:01.051775+08
1182	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-09-19 12:11:01.051775+08
1183	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-09-18 12:11:01.051775+08
1184	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-09-17 12:11:01.051775+08
1185	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-09-16 12:11:01.051775+08
1186	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-09-15 12:11:01.051775+08
1187	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-09-14 12:11:01.051775+08
1188	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-09-13 12:11:01.051775+08
1189	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-09-12 12:11:01.051775+08
1190	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-09-11 12:11:01.051775+08
1191	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-09-10 12:11:01.051775+08
1192	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-09-09 12:11:01.051775+08
1193	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-09-08 12:11:01.051775+08
1194	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-09-07 12:11:01.051775+08
1195	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-09-06 12:11:01.051775+08
1196	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-09-05 12:11:01.051775+08
1197	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-09-04 12:11:01.051775+08
1198	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-09-03 12:11:01.051775+08
1199	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-09-02 12:11:01.051775+08
1200	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-09-01 12:11:01.051775+08
1201	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-08-31 12:11:01.051775+08
1202	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-08-30 12:11:01.051775+08
1203	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-08-29 12:11:01.051775+08
1204	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-08-28 12:11:01.051775+08
1205	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-08-27 12:11:01.051775+08
1206	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-08-26 12:11:01.051775+08
1207	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-08-25 12:11:01.051775+08
1208	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-08-24 12:11:01.051775+08
1209	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-08-23 12:11:01.051775+08
1210	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-08-22 12:11:01.051775+08
1211	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-08-21 12:11:01.051775+08
1212	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-08-20 12:11:01.051775+08
1213	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-08-19 12:11:01.051775+08
1214	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-08-18 12:11:01.051775+08
1215	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-08-17 12:11:01.051775+08
1216	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-08-16 12:11:01.051775+08
1217	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-08-15 12:11:01.051775+08
1218	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-08-14 12:11:01.051775+08
1219	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-08-13 12:11:01.051775+08
1220	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-08-12 12:11:01.051775+08
1221	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-08-11 12:11:01.051775+08
1222	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-08-10 12:11:01.051775+08
1223	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-08-09 12:11:01.051775+08
1224	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-08-08 12:11:01.051775+08
1225	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-08-07 12:11:01.051775+08
1226	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-08-06 12:11:01.051775+08
1227	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-08-05 12:11:01.051775+08
1228	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-08-04 12:11:01.051775+08
1229	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-08-03 12:11:01.051775+08
1230	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-08-02 12:11:01.051775+08
1231	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-08-01 12:11:01.051775+08
1232	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-07-31 12:11:01.051775+08
1233	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-07-30 12:11:01.051775+08
1234	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-07-29 12:11:01.051775+08
1235	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-07-28 12:11:01.051775+08
1236	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-07-27 12:11:01.051775+08
1237	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-07-26 12:11:01.051775+08
1238	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-07-25 12:11:01.051775+08
1239	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-07-24 12:11:01.051775+08
1240	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-07-23 12:11:01.051775+08
1241	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-07-22 12:11:01.051775+08
1242	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-07-21 12:11:01.051775+08
1243	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-07-20 12:11:01.051775+08
1244	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-07-19 12:11:01.051775+08
1245	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-07-18 12:11:01.051775+08
1246	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-07-17 12:11:01.051775+08
1247	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-07-16 12:11:01.051775+08
1248	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-07-15 12:11:01.051775+08
1249	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-07-14 12:11:01.051775+08
1250	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-07-13 12:11:01.051775+08
1251	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-07-12 12:11:01.051775+08
1252	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-07-11 12:11:01.051775+08
1253	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-07-10 12:11:01.051775+08
1254	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-07-09 12:11:01.051775+08
1255	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-07-08 12:11:01.051775+08
1256	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-07-07 12:11:01.051775+08
1257	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-07-06 12:11:01.051775+08
1258	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-07-05 12:11:01.051775+08
1259	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-07-04 12:11:01.051775+08
1260	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-07-03 12:11:01.051775+08
1261	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-07-02 12:11:01.051775+08
1262	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-07-01 12:11:01.051775+08
1263	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-06-30 12:11:01.051775+08
1264	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-06-29 12:11:01.051775+08
1265	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-06-28 12:11:01.051775+08
1266	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-06-27 12:11:01.051775+08
1267	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-06-26 12:11:01.051775+08
1268	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-06-25 12:11:01.051775+08
1269	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-06-24 12:11:01.051775+08
1270	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-06-23 12:11:01.051775+08
1271	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-06-22 12:11:01.051775+08
1272	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-06-21 12:11:01.051775+08
1273	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-06-20 12:11:01.051775+08
1274	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-06-19 12:11:01.051775+08
1275	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-06-18 12:11:01.051775+08
1276	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-06-17 12:11:01.051775+08
1277	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-06-16 12:11:01.051775+08
1278	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-06-15 12:11:01.051775+08
1279	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-06-14 12:11:01.051775+08
1280	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-06-13 12:11:01.051775+08
1281	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-06-12 12:11:01.051775+08
1282	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-06-11 12:11:01.051775+08
1283	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-06-10 12:11:01.051775+08
1284	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-06-09 12:11:01.051775+08
1285	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-06-08 12:11:01.051775+08
1286	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-06-07 12:11:01.051775+08
1287	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-06-06 12:11:01.051775+08
1288	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-06-05 12:11:01.051775+08
1289	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-06-04 12:11:01.051775+08
1290	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-06-03 12:11:01.051775+08
1291	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-06-02 12:11:01.051775+08
1292	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-06-01 12:11:01.051775+08
1293	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-05-31 12:11:01.051775+08
1294	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-05-30 12:11:01.051775+08
1295	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-05-29 12:11:01.051775+08
1296	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-05-28 12:11:01.051775+08
1297	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-05-27 12:11:01.051775+08
1298	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-05-26 12:11:01.051775+08
1299	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-05-25 12:11:01.051775+08
1300	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-05-24 12:11:01.051775+08
1301	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-05-23 12:11:01.051775+08
1302	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-05-22 12:11:01.051775+08
1303	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-05-21 12:11:01.051775+08
1304	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-05-20 12:11:01.051775+08
1305	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-05-19 12:11:01.051775+08
1306	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-05-18 12:11:01.051775+08
1307	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-05-17 12:11:01.051775+08
1308	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-05-16 12:11:01.051775+08
1309	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-05-15 12:11:01.051775+08
1310	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-05-14 12:11:01.051775+08
1311	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-05-13 12:11:01.051775+08
1312	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-05-12 12:11:01.051775+08
1313	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-05-11 12:11:01.051775+08
1314	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-05-10 12:11:01.051775+08
1315	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-05-09 12:11:01.051775+08
1316	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-05-08 12:11:01.051775+08
1317	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-05-07 12:11:01.051775+08
1318	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-05-06 12:11:01.051775+08
1319	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-05-05 12:11:01.051775+08
1320	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-05-04 12:11:01.051775+08
1321	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-05-03 12:11:01.051775+08
1322	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-05-02 12:11:01.051775+08
1323	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-05-01 12:11:01.051775+08
1324	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-04-30 12:11:01.051775+08
1325	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-04-29 12:11:01.051775+08
1326	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-04-28 12:11:01.051775+08
1327	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-04-27 12:11:01.051775+08
1328	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-04-26 12:11:01.051775+08
1329	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-04-25 12:11:01.051775+08
1330	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-04-24 12:11:01.051775+08
1331	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-04-23 12:11:01.051775+08
1332	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-04-22 12:11:01.051775+08
1333	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-04-21 12:11:01.051775+08
1334	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-04-20 12:11:01.051775+08
1335	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-04-19 12:11:01.051775+08
1336	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-04-18 12:11:01.051775+08
1337	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-04-17 12:11:01.051775+08
1338	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-04-16 12:11:01.051775+08
1339	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-04-15 12:11:01.051775+08
1340	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-04-14 12:11:01.051775+08
1341	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-04-13 12:11:01.051775+08
1342	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-04-12 12:11:01.051775+08
1343	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-04-11 12:11:01.051775+08
1344	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-04-10 12:11:01.051775+08
1345	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-04-09 12:11:01.051775+08
1346	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-04-08 12:11:01.051775+08
1347	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-04-07 12:11:01.051775+08
1348	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-04-06 12:11:01.051775+08
1349	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-04-05 12:11:01.051775+08
1350	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-04-04 12:11:01.051775+08
1351	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-04-03 12:11:01.051775+08
1352	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-04-02 12:11:01.051775+08
1353	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-04-01 12:11:01.051775+08
1354	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-03-31 12:11:01.051775+08
1355	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-03-30 12:11:01.051775+08
1356	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-03-29 12:11:01.051775+08
1357	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-03-28 12:11:01.051775+08
1358	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-03-27 12:11:01.051775+08
1359	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-03-26 12:11:01.051775+08
1360	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-03-25 12:11:01.051775+08
1361	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-03-24 12:11:01.051775+08
1362	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-03-23 12:11:01.051775+08
1363	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-03-22 12:11:01.051775+08
1364	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-03-21 12:11:01.051775+08
1365	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-03-20 12:11:01.051775+08
1366	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-03-19 12:11:01.051775+08
1367	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-03-18 12:11:01.051775+08
1368	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-03-17 12:11:01.051775+08
1369	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-03-16 12:11:01.051775+08
1370	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-03-15 12:11:01.051775+08
1371	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-03-14 12:11:01.051775+08
1372	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-03-13 12:11:01.051775+08
1373	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-03-12 12:11:01.051775+08
1374	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-03-11 12:11:01.051775+08
1375	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-03-10 12:11:01.051775+08
1376	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-03-09 12:11:01.051775+08
1377	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-03-08 12:11:01.051775+08
1378	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-03-07 12:11:01.051775+08
1379	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-03-06 12:11:01.051775+08
1380	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-03-05 12:11:01.051775+08
1381	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-03-04 12:11:01.051775+08
1382	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-03-03 12:11:01.051775+08
1383	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-03-02 12:11:01.051775+08
1384	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-03-01 12:11:01.051775+08
1385	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-02-28 12:11:01.051775+08
1386	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-02-27 12:11:01.051775+08
1387	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-02-26 12:11:01.051775+08
1388	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-02-25 12:11:01.051775+08
1389	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-02-24 12:11:01.051775+08
1390	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-02-23 12:11:01.051775+08
1391	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-02-22 12:11:01.051775+08
1392	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-02-21 12:11:01.051775+08
1393	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-02-20 12:11:01.051775+08
1394	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-02-19 12:11:01.051775+08
1395	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-02-18 12:11:01.051775+08
1396	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-02-17 12:11:01.051775+08
1397	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-02-16 12:11:01.051775+08
1398	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-02-15 12:11:01.051775+08
1399	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-02-14 12:11:01.051775+08
1400	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-02-13 12:11:01.051775+08
1401	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-02-12 12:11:01.051775+08
1402	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-02-11 12:11:01.051775+08
1403	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-02-10 12:11:01.051775+08
1404	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-02-09 12:11:01.051775+08
1405	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-02-08 12:11:01.051775+08
1406	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-02-07 12:11:01.051775+08
1407	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-02-06 12:11:01.051775+08
1408	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-02-05 12:11:01.051775+08
1409	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-02-04 12:11:01.051775+08
1410	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-02-03 12:11:01.051775+08
1411	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-02-02 12:11:01.051775+08
1412	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-02-01 12:11:01.051775+08
1413	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-01-31 12:11:01.051775+08
1414	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-01-30 12:11:01.051775+08
1415	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-01-29 12:11:01.051775+08
1416	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-01-28 12:11:01.051775+08
1417	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-01-27 12:11:01.051775+08
1418	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-01-26 12:11:01.051775+08
1419	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-01-25 12:11:01.051775+08
1420	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-01-24 12:11:01.051775+08
1421	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-01-23 12:11:01.051775+08
1422	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-01-22 12:11:01.051775+08
1423	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-01-21 12:11:01.051775+08
1424	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-01-20 12:11:01.051775+08
1425	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-01-19 12:11:01.051775+08
1426	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-01-18 12:11:01.051775+08
1427	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-01-17 12:11:01.051775+08
1428	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-01-16 12:11:01.051775+08
1429	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-01-15 12:11:01.051775+08
1430	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-01-14 12:11:01.051775+08
1431	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-01-13 12:11:01.051775+08
1432	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-01-12 12:11:01.051775+08
1433	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-01-11 12:11:01.051775+08
1434	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-01-10 12:11:01.051775+08
1435	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-01-09 12:11:01.051775+08
1436	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-01-08 12:11:01.051775+08
1437	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-01-07 12:11:01.051775+08
1438	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-01-06 12:11:01.051775+08
1439	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-01-05 12:11:01.051775+08
1440	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-01-04 12:11:01.051775+08
1441	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-01-03 12:11:01.051775+08
1442	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-01-02 12:11:01.051775+08
1443	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-01-01 12:11:01.051775+08
1444	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2024-12-31 12:11:01.051775+08
1445	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2024-12-30 12:11:01.051775+08
1446	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2024-12-29 12:11:01.051775+08
1447	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2024-12-28 12:11:01.051775+08
1448	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2024-12-27 12:11:01.051775+08
1449	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2024-12-26 12:11:01.051775+08
1450	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2024-12-25 12:11:01.051775+08
1451	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2024-12-24 12:11:01.051775+08
1452	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2024-12-23 12:11:01.051775+08
1453	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2024-12-22 12:11:01.051775+08
1454	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2024-12-21 12:11:01.051775+08
1455	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2024-12-20 12:11:01.051775+08
1456	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2024-12-19 12:11:01.051775+08
1457	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2024-12-18 12:11:01.051775+08
1458	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2024-12-17 12:11:01.051775+08
1459	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2024-12-16 12:11:01.051775+08
1460	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-12-15 12:11:01.051775+08
1461	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-12-14 12:11:01.051775+08
1462	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-12-13 12:11:01.051775+08
1463	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-12-12 12:11:01.051775+08
1464	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-12-11 12:11:01.051775+08
1465	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-12-10 12:11:01.051775+08
1466	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-12-09 12:11:01.051775+08
1467	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-12-08 12:11:01.051775+08
1468	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-12-07 12:11:01.051775+08
1469	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-12-06 12:11:01.051775+08
1470	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-12-05 12:11:01.051775+08
1471	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-12-04 12:11:01.051775+08
1472	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-12-03 12:11:01.051775+08
1473	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-12-02 12:11:01.051775+08
1474	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-12-01 12:11:01.051775+08
1475	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-11-30 12:11:01.051775+08
1476	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-11-29 12:11:01.051775+08
1477	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-11-28 12:11:01.051775+08
1478	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-11-27 12:11:01.051775+08
1479	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-11-26 12:11:01.051775+08
1480	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-11-25 12:11:01.051775+08
1481	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-11-24 12:11:01.051775+08
1482	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-11-23 12:11:01.051775+08
1483	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-11-22 12:11:01.051775+08
1484	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-11-21 12:11:01.051775+08
1485	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-11-20 12:11:01.051775+08
1486	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-11-19 12:11:01.051775+08
1487	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-11-18 12:11:01.051775+08
1488	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-11-17 12:11:01.051775+08
1489	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-11-16 12:11:01.051775+08
1490	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-11-15 12:11:01.051775+08
1491	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-11-14 12:11:01.051775+08
1492	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-11-13 12:11:01.051775+08
1493	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-11-12 12:11:01.051775+08
1494	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-11-11 12:11:01.051775+08
1495	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-11-10 12:11:01.051775+08
1496	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-11-09 12:11:01.051775+08
1497	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-11-08 12:11:01.051775+08
1498	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-11-07 12:11:01.051775+08
1499	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-11-06 12:11:01.051775+08
1500	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-11-05 12:11:01.051775+08
1501	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-11-04 12:11:01.051775+08
1502	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-11-03 12:11:01.051775+08
1503	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-11-02 12:11:01.051775+08
1504	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-11-01 12:11:01.051775+08
1505	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-10-31 12:11:01.051775+08
1506	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-10-30 12:11:01.051775+08
1507	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-10-29 12:11:01.051775+08
1508	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-10-28 12:11:01.051775+08
1509	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-10-27 12:11:01.051775+08
1510	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-10-26 12:11:01.051775+08
1511	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-10-25 12:11:01.051775+08
1512	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-10-24 12:11:01.051775+08
1513	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-10-23 12:11:01.051775+08
1514	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-10-22 12:11:01.051775+08
1515	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-10-21 12:11:01.051775+08
1516	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-10-20 12:11:01.051775+08
1517	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-10-19 12:11:01.051775+08
1518	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-10-18 12:11:01.051775+08
1519	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-10-17 12:11:01.051775+08
1520	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-10-16 12:11:01.051775+08
1521	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-10-15 12:11:01.051775+08
1522	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-10-14 12:11:01.051775+08
1523	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-10-13 12:11:01.051775+08
1524	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-10-12 12:11:01.051775+08
1525	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-10-11 12:11:01.051775+08
1526	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-10-10 12:11:01.051775+08
1527	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-10-09 12:11:01.051775+08
1528	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-10-08 12:11:01.051775+08
1529	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-10-07 12:11:01.051775+08
1530	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-10-06 12:11:01.051775+08
1531	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-10-05 12:11:01.051775+08
1532	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-10-04 12:11:01.051775+08
1533	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-10-03 12:11:01.051775+08
1534	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-10-02 12:11:01.051775+08
1535	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-10-01 12:11:01.051775+08
1536	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-09-30 12:11:01.051775+08
1537	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-09-29 12:11:01.051775+08
1538	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-09-28 12:11:01.051775+08
1539	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-09-27 12:11:01.051775+08
1540	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-09-26 12:11:01.051775+08
1541	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-09-25 12:11:01.051775+08
1542	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-09-24 12:11:01.051775+08
1543	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-09-23 12:11:01.051775+08
1544	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-09-22 12:11:01.051775+08
1545	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-09-21 12:11:01.051775+08
1546	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-09-20 12:11:01.051775+08
1547	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-09-19 12:11:01.051775+08
1548	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-09-18 12:11:01.051775+08
1549	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-09-17 12:11:01.051775+08
1550	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-09-16 12:11:01.051775+08
1551	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-09-15 12:11:01.051775+08
1552	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-09-14 12:11:01.051775+08
1553	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-09-13 12:11:01.051775+08
1554	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-09-12 12:11:01.051775+08
1555	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-09-11 12:11:01.051775+08
1556	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-09-10 12:11:01.051775+08
1557	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-09-09 12:11:01.051775+08
1558	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-09-08 12:11:01.051775+08
1559	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-09-07 12:11:01.051775+08
1560	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-09-06 12:11:01.051775+08
1561	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-09-05 12:11:01.051775+08
1562	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-09-04 12:11:01.051775+08
1563	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-09-03 12:11:01.051775+08
1564	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-09-02 12:11:01.051775+08
1565	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-09-01 12:11:01.051775+08
1566	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-08-31 12:11:01.051775+08
1567	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-08-30 12:11:01.051775+08
1568	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-08-29 12:11:01.051775+08
1569	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-08-28 12:11:01.051775+08
1570	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-08-27 12:11:01.051775+08
1571	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-08-26 12:11:01.051775+08
1572	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-08-25 12:11:01.051775+08
1573	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-08-24 12:11:01.051775+08
1574	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-08-23 12:11:01.051775+08
1575	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-08-22 12:11:01.051775+08
1576	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-08-21 12:11:01.051775+08
1577	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-08-20 12:11:01.051775+08
1578	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-08-19 12:11:01.051775+08
1579	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-08-18 12:11:01.051775+08
1580	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-08-17 12:11:01.051775+08
1581	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-08-16 12:11:01.051775+08
1582	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-08-15 12:11:01.051775+08
1583	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-08-14 12:11:01.051775+08
1584	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-08-13 12:11:01.051775+08
1585	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-08-12 12:11:01.051775+08
1586	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-08-11 12:11:01.051775+08
1587	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-08-10 12:11:01.051775+08
1588	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-08-09 12:11:01.051775+08
1589	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-08-08 12:11:01.051775+08
1590	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-08-07 12:11:01.051775+08
1591	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-08-06 12:11:01.051775+08
1592	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-08-05 12:11:01.051775+08
1593	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-08-04 12:11:01.051775+08
1594	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-08-03 12:11:01.051775+08
1595	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-08-02 12:11:01.051775+08
1596	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-08-01 12:11:01.051775+08
1597	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-07-31 12:11:01.051775+08
1598	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-07-30 12:11:01.051775+08
1599	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-07-29 12:11:01.051775+08
1600	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-07-28 12:11:01.051775+08
1601	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-07-27 12:11:01.051775+08
1602	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-07-26 12:11:01.051775+08
1603	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-07-25 12:11:01.051775+08
1604	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-07-24 12:11:01.051775+08
1605	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-07-23 12:11:01.051775+08
1606	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-07-22 12:11:01.051775+08
1607	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-07-21 12:11:01.051775+08
1608	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-07-20 12:11:01.051775+08
1609	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-07-19 12:11:01.051775+08
1610	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-07-18 12:11:01.051775+08
1611	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-07-17 12:11:01.051775+08
1612	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-07-16 12:11:01.051775+08
1613	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-07-15 12:11:01.051775+08
1614	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-07-14 12:11:01.051775+08
1615	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-07-13 12:11:01.051775+08
1616	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-07-12 12:11:01.051775+08
1617	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-07-11 12:11:01.051775+08
1618	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-07-10 12:11:01.051775+08
1619	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-07-09 12:11:01.051775+08
1620	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-07-08 12:11:01.051775+08
1621	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-07-07 12:11:01.051775+08
1622	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-07-06 12:11:01.051775+08
1623	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-07-05 12:11:01.051775+08
1624	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-07-04 12:11:01.051775+08
1625	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-07-03 12:11:01.051775+08
1626	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-07-02 12:11:01.051775+08
1627	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-07-01 12:11:01.051775+08
1628	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-06-30 12:11:01.051775+08
1629	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-06-29 12:11:01.051775+08
1630	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-06-28 12:11:01.051775+08
1631	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-06-27 12:11:01.051775+08
1632	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-06-26 12:11:01.051775+08
1633	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-06-25 12:11:01.051775+08
1634	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-06-24 12:11:01.051775+08
1635	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-06-23 12:11:01.051775+08
1636	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-06-22 12:11:01.051775+08
1637	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-06-21 12:11:01.051775+08
1638	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-06-20 12:11:01.051775+08
1639	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-06-19 12:11:01.051775+08
1640	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-06-18 12:11:01.051775+08
1641	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-06-17 12:11:01.051775+08
1642	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-06-16 12:11:01.051775+08
1643	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-06-15 12:11:01.051775+08
1644	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-06-14 12:11:01.051775+08
1645	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-06-13 12:11:01.051775+08
1646	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-06-12 12:11:01.051775+08
1647	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-06-11 12:11:01.051775+08
1648	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-06-10 12:11:01.051775+08
1649	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-06-09 12:11:01.051775+08
1650	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-06-08 12:11:01.051775+08
1651	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-06-07 12:11:01.051775+08
1652	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-06-06 12:11:01.051775+08
1653	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-06-05 12:11:01.051775+08
1654	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-06-04 12:11:01.051775+08
1655	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-06-03 12:11:01.051775+08
1656	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-06-02 12:11:01.051775+08
1657	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-06-01 12:11:01.051775+08
1658	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-05-31 12:11:01.051775+08
1659	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-05-30 12:11:01.051775+08
1660	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-05-29 12:11:01.051775+08
1661	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-05-28 12:11:01.051775+08
1662	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-05-27 12:11:01.051775+08
1663	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-05-26 12:11:01.051775+08
1664	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-05-25 12:11:01.051775+08
1665	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-05-24 12:11:01.051775+08
1666	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-05-23 12:11:01.051775+08
1667	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-05-22 12:11:01.051775+08
1668	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-05-21 12:11:01.051775+08
1669	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-05-20 12:11:01.051775+08
1670	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-05-19 12:11:01.051775+08
1671	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-05-18 12:11:01.051775+08
1672	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-05-17 12:11:01.051775+08
1673	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-05-16 12:11:01.051775+08
1674	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-05-15 12:11:01.051775+08
1675	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-05-14 12:11:01.051775+08
1676	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-05-13 12:11:01.051775+08
1677	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-05-12 12:11:01.051775+08
1678	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-05-11 12:11:01.051775+08
1679	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-05-10 12:11:01.051775+08
1680	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-05-09 12:11:01.051775+08
1681	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-05-08 12:11:01.051775+08
1682	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-05-07 12:11:01.051775+08
1683	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-05-06 12:11:01.051775+08
1684	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-05-05 12:11:01.051775+08
1685	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-05-04 12:11:01.051775+08
1686	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-05-03 12:11:01.051775+08
1687	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-05-02 12:11:01.051775+08
1688	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-05-01 12:11:01.051775+08
1689	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-04-30 12:11:01.051775+08
1690	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-04-29 12:11:01.051775+08
1691	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-04-28 12:11:01.051775+08
1692	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-04-27 12:11:01.051775+08
1693	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-04-26 12:11:01.051775+08
1694	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-04-25 12:11:01.051775+08
1695	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-04-24 12:11:01.051775+08
1696	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-04-23 12:11:01.051775+08
1697	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-04-22 12:11:01.051775+08
1698	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-04-21 12:11:01.051775+08
1699	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-04-20 12:11:01.051775+08
1700	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-04-19 12:11:01.051775+08
1701	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-04-18 12:11:01.051775+08
1702	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-04-17 12:11:01.051775+08
1703	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-04-16 12:11:01.051775+08
1704	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-04-15 12:11:01.051775+08
1705	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-04-14 12:11:01.051775+08
1706	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-04-13 12:11:01.051775+08
1707	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-04-12 12:11:01.051775+08
1708	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-04-11 12:11:01.051775+08
1709	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-04-10 12:11:01.051775+08
1710	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-04-09 12:11:01.051775+08
1711	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-04-08 12:11:01.051775+08
1712	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-04-07 12:11:01.051775+08
1713	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-04-06 12:11:01.051775+08
1714	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-04-05 12:11:01.051775+08
1715	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-04-04 12:11:01.051775+08
1716	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-04-03 12:11:01.051775+08
1717	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-04-02 12:11:01.051775+08
1718	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-04-01 12:11:01.051775+08
1719	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-03-31 12:11:01.051775+08
1720	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-03-30 12:11:01.051775+08
1721	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-03-29 12:11:01.051775+08
1722	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-03-28 12:11:01.051775+08
1723	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-03-27 12:11:01.051775+08
1724	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-03-26 12:11:01.051775+08
1725	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-03-25 12:11:01.051775+08
1726	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-03-24 12:11:01.051775+08
1727	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-03-23 12:11:01.051775+08
1728	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-03-22 12:11:01.051775+08
1729	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-03-21 12:11:01.051775+08
1730	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-03-20 12:11:01.051775+08
1731	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-03-19 12:11:01.051775+08
1732	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-03-18 12:11:01.051775+08
1733	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-03-17 12:11:01.051775+08
1734	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-03-16 12:11:01.051775+08
1735	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-03-15 12:11:01.051775+08
1736	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-03-14 12:11:01.051775+08
1737	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-03-13 12:11:01.051775+08
1738	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-03-12 12:11:01.051775+08
1739	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-03-11 12:11:01.051775+08
1740	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-03-10 12:11:01.051775+08
1741	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-03-09 12:11:01.051775+08
1742	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-03-08 12:11:01.051775+08
1743	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-03-07 12:11:01.051775+08
1744	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-03-06 12:11:01.051775+08
1745	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-03-05 12:11:01.051775+08
1746	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-03-04 12:11:01.051775+08
1747	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-03-03 12:11:01.051775+08
1748	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-03-02 12:11:01.051775+08
1749	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-03-01 12:11:01.051775+08
1750	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-02-28 12:11:01.051775+08
1751	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-02-27 12:11:01.051775+08
1752	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-02-26 12:11:01.051775+08
1753	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-02-25 12:11:01.051775+08
1754	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-02-24 12:11:01.051775+08
1755	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-02-23 12:11:01.051775+08
1756	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-02-22 12:11:01.051775+08
1757	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-02-21 12:11:01.051775+08
1758	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-02-20 12:11:01.051775+08
1759	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-02-19 12:11:01.051775+08
1760	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-02-18 12:11:01.051775+08
1761	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-02-17 12:11:01.051775+08
1762	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-02-16 12:11:01.051775+08
1763	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-02-15 12:11:01.051775+08
1764	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-02-14 12:11:01.051775+08
1765	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-02-13 12:11:01.051775+08
1766	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-02-12 12:11:01.051775+08
1767	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-02-11 12:11:01.051775+08
1768	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-02-10 12:11:01.051775+08
1769	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-02-09 12:11:01.051775+08
1770	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-02-08 12:11:01.051775+08
1771	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-02-07 12:11:01.051775+08
1772	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-02-06 12:11:01.051775+08
1773	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-02-05 12:11:01.051775+08
1774	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-02-04 12:11:01.051775+08
1775	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-02-03 12:11:01.051775+08
1776	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-02-02 12:11:01.051775+08
1777	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-02-01 12:11:01.051775+08
1778	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-01-31 12:11:01.051775+08
1779	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-01-30 12:11:01.051775+08
1780	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-01-29 12:11:01.051775+08
1781	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-01-28 12:11:01.051775+08
1782	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-01-27 12:11:01.051775+08
1783	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-01-26 12:11:01.051775+08
1784	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-01-25 12:11:01.051775+08
1785	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-01-24 12:11:01.051775+08
1786	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-01-23 12:11:01.051775+08
1787	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-01-22 12:11:01.051775+08
1788	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-01-21 12:11:01.051775+08
1789	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-01-20 12:11:01.051775+08
1790	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-01-19 12:11:01.051775+08
1791	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-01-18 12:11:01.051775+08
1792	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-01-17 12:11:01.051775+08
1793	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-01-16 12:11:01.051775+08
1794	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-01-15 12:11:01.051775+08
1795	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-01-14 12:11:01.051775+08
1796	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-01-13 12:11:01.051775+08
1797	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-01-12 12:11:01.051775+08
1798	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-01-11 12:11:01.051775+08
1799	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-01-10 12:11:01.051775+08
1800	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-01-09 12:11:01.051775+08
1801	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-01-08 12:11:01.051775+08
1802	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-01-07 12:11:01.051775+08
1803	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-01-06 12:11:01.051775+08
1804	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-01-05 12:11:01.051775+08
1805	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-01-04 12:11:01.051775+08
1806	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-01-03 12:11:01.051775+08
1807	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-01-02 12:11:01.051775+08
1808	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-01-01 12:11:01.051775+08
1809	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-12-31 12:11:01.051775+08
1810	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-12-30 12:11:01.051775+08
1811	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-12-29 12:11:01.051775+08
1812	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-12-28 12:11:01.051775+08
1813	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-12-27 12:11:01.051775+08
1814	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-12-26 12:11:01.051775+08
1815	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-12-25 12:11:01.051775+08
1816	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-12-24 12:11:01.051775+08
1817	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-12-23 12:11:01.051775+08
1818	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-12-22 12:11:01.051775+08
1819	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-12-21 12:11:01.051775+08
1820	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-12-20 12:11:01.051775+08
1821	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-12-19 12:11:01.051775+08
1822	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-12-18 12:11:01.051775+08
1823	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-12-17 12:11:01.051775+08
1824	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-12-16 12:11:01.051775+08
1825	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-12-15 12:11:01.051775+08
1826	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-12-14 12:11:01.051775+08
1827	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-12-13 12:11:01.051775+08
1828	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-12-12 12:11:01.051775+08
1829	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-12-11 12:11:01.051775+08
1830	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-12-10 12:11:01.051775+08
1831	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-12-09 12:11:01.051775+08
1832	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-12-08 12:11:01.051775+08
1833	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-12-07 12:11:01.051775+08
1834	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-12-06 12:11:01.051775+08
1835	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-12-05 12:11:01.051775+08
1836	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-12-04 12:11:01.051775+08
1837	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-12-03 12:11:01.051775+08
1838	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-12-02 12:11:01.051775+08
1839	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-12-01 12:11:01.051775+08
1840	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-11-30 12:11:01.051775+08
1841	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-11-29 12:11:01.051775+08
1842	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-11-28 12:11:01.051775+08
1843	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-11-27 12:11:01.051775+08
1844	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-11-26 12:11:01.051775+08
1845	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-11-25 12:11:01.051775+08
1846	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-11-24 12:11:01.051775+08
1847	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-11-23 12:11:01.051775+08
1848	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-11-22 12:11:01.051775+08
1849	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-11-21 12:11:01.051775+08
1850	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-11-20 12:11:01.051775+08
1851	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-11-19 12:11:01.051775+08
1852	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-11-18 12:11:01.051775+08
1853	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-11-17 12:11:01.051775+08
1854	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-11-16 12:11:01.051775+08
1855	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-11-15 12:11:01.051775+08
1856	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-11-14 12:11:01.051775+08
1857	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-11-13 12:11:01.051775+08
1858	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-11-12 12:11:01.051775+08
1859	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-11-11 12:11:01.051775+08
1860	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-11-10 12:11:01.051775+08
1861	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-11-09 12:11:01.051775+08
1862	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-11-08 12:11:01.051775+08
1863	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-11-07 12:11:01.051775+08
1864	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-11-06 12:11:01.051775+08
1865	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-11-05 12:11:01.051775+08
1866	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-11-04 12:11:01.051775+08
1867	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-11-03 12:11:01.051775+08
1868	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-11-02 12:11:01.051775+08
1869	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-11-01 12:11:01.051775+08
1870	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-10-31 12:11:01.051775+08
1871	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-10-30 12:11:01.051775+08
1872	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-10-29 12:11:01.051775+08
1873	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-10-28 12:11:01.051775+08
1874	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-10-27 12:11:01.051775+08
1875	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-10-26 12:11:01.051775+08
1876	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-10-25 12:11:01.051775+08
1877	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-10-24 12:11:01.051775+08
1878	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-10-23 12:11:01.051775+08
1879	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-10-22 12:11:01.051775+08
1880	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-10-21 12:11:01.051775+08
1881	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-10-20 12:11:01.051775+08
1882	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-10-19 12:11:01.051775+08
1883	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-10-18 12:11:01.051775+08
1884	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-10-17 12:11:01.051775+08
1885	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-10-16 12:11:01.051775+08
1886	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-10-15 12:11:01.051775+08
1887	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-10-14 12:11:01.051775+08
1888	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-10-13 12:11:01.051775+08
1889	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-10-12 12:11:01.051775+08
1890	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-10-11 12:11:01.051775+08
1891	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-10-10 12:11:01.051775+08
1892	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-10-09 12:11:01.051775+08
1893	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-10-08 12:11:01.051775+08
1894	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-10-07 12:11:01.051775+08
1895	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-10-06 12:11:01.051775+08
1896	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-10-05 12:11:01.051775+08
1897	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-10-04 12:11:01.051775+08
1898	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-10-03 12:11:01.051775+08
1899	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-10-02 12:11:01.051775+08
1900	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-10-01 12:11:01.051775+08
1901	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-09-30 12:11:01.051775+08
1902	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-09-29 12:11:01.051775+08
1903	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-09-28 12:11:01.051775+08
1904	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-09-27 12:11:01.051775+08
1905	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-09-26 12:11:01.051775+08
1906	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-09-25 12:11:01.051775+08
1907	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-09-24 12:11:01.051775+08
1908	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-09-23 12:11:01.051775+08
1909	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-09-22 12:11:01.051775+08
1910	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-09-21 12:11:01.051775+08
1911	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-09-20 12:11:01.051775+08
1912	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-09-19 12:11:01.051775+08
1913	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-09-18 12:11:01.051775+08
1914	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-09-17 12:11:01.051775+08
1915	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-09-16 12:11:01.051775+08
1916	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-09-15 12:11:01.051775+08
1917	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-09-14 12:11:01.051775+08
1918	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-09-13 12:11:01.051775+08
1919	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-09-12 12:11:01.051775+08
1920	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-09-11 12:11:01.051775+08
1921	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-09-10 12:11:01.051775+08
1922	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-09-09 12:11:01.051775+08
1923	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-09-08 12:11:01.051775+08
1924	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-09-07 12:11:01.051775+08
1925	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-09-06 12:11:01.051775+08
1926	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-09-05 12:11:01.051775+08
1927	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-09-04 12:11:01.051775+08
1928	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-09-03 12:11:01.051775+08
1929	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-09-02 12:11:01.051775+08
1930	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-09-01 12:11:01.051775+08
1931	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-08-31 12:11:01.051775+08
1932	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-08-30 12:11:01.051775+08
1933	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-08-29 12:11:01.051775+08
1934	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-08-28 12:11:01.051775+08
1935	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-08-27 12:11:01.051775+08
1936	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-08-26 12:11:01.051775+08
1937	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-08-25 12:11:01.051775+08
1938	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-08-24 12:11:01.051775+08
1939	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-08-23 12:11:01.051775+08
1940	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-08-22 12:11:01.051775+08
1941	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-08-21 12:11:01.051775+08
1942	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-08-20 12:11:01.051775+08
1943	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-08-19 12:11:01.051775+08
1944	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-08-18 12:11:01.051775+08
1945	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-08-17 12:11:01.051775+08
1946	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-08-16 12:11:01.051775+08
1947	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-08-15 12:11:01.051775+08
1948	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-08-14 12:11:01.051775+08
1949	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-08-13 12:11:01.051775+08
1950	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-08-12 12:11:01.051775+08
1951	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-08-11 12:11:01.051775+08
1952	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-08-10 12:11:01.051775+08
1953	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-08-09 12:11:01.051775+08
1954	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-08-08 12:11:01.051775+08
1955	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-08-07 12:11:01.051775+08
1956	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-08-06 12:11:01.051775+08
1957	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-08-05 12:11:01.051775+08
1958	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-08-04 12:11:01.051775+08
1959	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-08-03 12:11:01.051775+08
1960	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-08-02 12:11:01.051775+08
1961	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-08-01 12:11:01.051775+08
1962	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-07-31 12:11:01.051775+08
1963	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-07-30 12:11:01.051775+08
1964	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-07-29 12:11:01.051775+08
1965	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-07-28 12:11:01.051775+08
1966	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-07-27 12:11:01.051775+08
1967	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-07-26 12:11:01.051775+08
1968	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-07-25 12:11:01.051775+08
1969	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-07-24 12:11:01.051775+08
1970	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-07-23 12:11:01.051775+08
1971	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-07-22 12:11:01.051775+08
1972	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-07-21 12:11:01.051775+08
1973	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-07-20 12:11:01.051775+08
1974	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-07-19 12:11:01.051775+08
1975	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-07-18 12:11:01.051775+08
1976	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-07-17 12:11:01.051775+08
1977	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-07-16 12:11:01.051775+08
1978	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-07-15 12:11:01.051775+08
1979	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-07-14 12:11:01.051775+08
1980	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-07-13 12:11:01.051775+08
1981	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-07-12 12:11:01.051775+08
1982	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-07-11 12:11:01.051775+08
1983	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-07-10 12:11:01.051775+08
1984	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-07-09 12:11:01.051775+08
1985	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-07-08 12:11:01.051775+08
1986	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-07-07 12:11:01.051775+08
1987	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-07-06 12:11:01.051775+08
1988	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-07-05 12:11:01.051775+08
1989	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-07-04 12:11:01.051775+08
1990	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-07-03 12:11:01.051775+08
1991	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-07-02 12:11:01.051775+08
1992	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-07-01 12:11:01.051775+08
1993	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-06-30 12:11:01.051775+08
1994	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-06-29 12:11:01.051775+08
1995	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-06-28 12:11:01.051775+08
1996	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-06-27 12:11:01.051775+08
1997	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-06-26 12:11:01.051775+08
1998	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-06-25 12:11:01.051775+08
1999	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-06-24 12:11:01.051775+08
2000	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-06-23 12:11:01.051775+08
2001	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-06-22 12:11:01.051775+08
2002	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-06-21 12:11:01.051775+08
2003	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-06-20 12:11:01.051775+08
2004	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-06-19 12:11:01.051775+08
2005	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-06-18 12:11:01.051775+08
2006	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-06-17 12:11:01.051775+08
2007	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-06-16 12:11:01.051775+08
2008	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-06-15 12:11:01.051775+08
2009	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-06-14 12:11:01.051775+08
2010	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-06-13 12:11:01.051775+08
2011	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-06-12 12:11:01.051775+08
2012	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-06-11 12:11:01.051775+08
2013	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-06-10 12:11:01.051775+08
2014	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-06-09 12:11:01.051775+08
2015	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-06-08 12:11:01.051775+08
2016	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-06-07 12:11:01.051775+08
2017	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-06-06 12:11:01.051775+08
2018	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-06-05 12:11:01.051775+08
2019	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-06-04 12:11:01.051775+08
2020	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-06-03 12:11:01.051775+08
2021	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-06-02 12:11:01.051775+08
2022	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-06-01 12:11:01.051775+08
2023	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-05-31 12:11:01.051775+08
2024	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-05-30 12:11:01.051775+08
2025	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-05-29 12:11:01.051775+08
2026	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-05-28 12:11:01.051775+08
2027	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-05-27 12:11:01.051775+08
2028	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-05-26 12:11:01.051775+08
2029	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-05-25 12:11:01.051775+08
2030	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-05-24 12:11:01.051775+08
2031	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-05-23 12:11:01.051775+08
2032	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-05-22 12:11:01.051775+08
2033	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-05-21 12:11:01.051775+08
2034	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-05-20 12:11:01.051775+08
2035	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-05-19 12:11:01.051775+08
2036	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-05-18 12:11:01.051775+08
2037	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-05-17 12:11:01.051775+08
2038	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-05-16 12:11:01.051775+08
2039	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-05-15 12:11:01.051775+08
2040	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-05-14 12:11:01.051775+08
2041	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-05-13 12:11:01.051775+08
2042	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-05-12 12:11:01.051775+08
2043	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-05-11 12:11:01.051775+08
2044	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-05-10 12:11:01.051775+08
2045	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-05-09 12:11:01.051775+08
2046	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-05-08 12:11:01.051775+08
2047	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-05-07 12:11:01.051775+08
2048	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-05-06 12:11:01.051775+08
2049	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-05-05 12:11:01.051775+08
2050	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-05-04 12:11:01.051775+08
2051	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-05-03 12:11:01.051775+08
2052	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-05-02 12:11:01.051775+08
2053	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-05-01 12:11:01.051775+08
2054	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-04-30 12:11:01.051775+08
2055	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-04-29 12:11:01.051775+08
2056	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-04-28 12:11:01.051775+08
2057	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-04-27 12:11:01.051775+08
2058	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-04-26 12:11:01.051775+08
2059	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-04-25 12:11:01.051775+08
2060	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-04-24 12:11:01.051775+08
2061	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-04-23 12:11:01.051775+08
2062	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-04-22 12:11:01.051775+08
2063	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-04-21 12:11:01.051775+08
2064	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-04-20 12:11:01.051775+08
2065	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-04-19 12:11:01.051775+08
2066	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-04-18 12:11:01.051775+08
2067	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-04-17 12:11:01.051775+08
2068	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-04-16 12:11:01.051775+08
2069	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-04-15 12:11:01.051775+08
2070	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-04-14 12:11:01.051775+08
2071	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-04-13 12:11:01.051775+08
2072	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-04-12 12:11:01.051775+08
2073	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-04-11 12:11:01.051775+08
2074	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-04-10 12:11:01.051775+08
2075	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-04-09 12:11:01.051775+08
2076	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-04-08 12:11:01.051775+08
2077	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-04-07 12:11:01.051775+08
2078	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-04-06 12:11:01.051775+08
2079	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-04-05 12:11:01.051775+08
2080	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-04-04 12:11:01.051775+08
2081	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-04-03 12:11:01.051775+08
2082	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-04-02 12:11:01.051775+08
2083	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-04-01 12:11:01.051775+08
2084	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-03-31 12:11:01.051775+08
2085	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-03-30 12:11:01.051775+08
2086	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-03-29 12:11:01.051775+08
2087	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-03-28 12:11:01.051775+08
2088	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-03-27 12:11:01.051775+08
2089	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-03-26 12:11:01.051775+08
2090	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-03-25 12:11:01.051775+08
2091	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-03-24 12:11:01.051775+08
2092	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-03-23 12:11:01.051775+08
2093	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-03-22 12:11:01.051775+08
2094	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-03-21 12:11:01.051775+08
2095	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-03-20 12:11:01.051775+08
2096	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-03-19 12:11:01.051775+08
2097	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-03-18 12:11:01.051775+08
2098	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-03-17 12:11:01.051775+08
2099	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-03-16 12:11:01.051775+08
2100	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-03-15 12:11:01.051775+08
2101	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-03-14 12:11:01.051775+08
2102	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-03-13 12:11:01.051775+08
2103	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-03-12 12:11:01.051775+08
2104	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-03-11 12:11:01.051775+08
2105	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-03-10 12:11:01.051775+08
2106	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-03-09 12:11:01.051775+08
2107	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-03-08 12:11:01.051775+08
2108	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-03-07 12:11:01.051775+08
2109	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-03-06 12:11:01.051775+08
2110	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-03-05 12:11:01.051775+08
2111	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-03-04 12:11:01.051775+08
2112	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-03-03 12:11:01.051775+08
2113	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-03-02 12:11:01.051775+08
2114	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-03-01 12:11:01.051775+08
2115	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-02-28 12:11:01.051775+08
2116	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-02-27 12:11:01.051775+08
2117	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-02-26 12:11:01.051775+08
2118	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-02-25 12:11:01.051775+08
2119	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-02-24 12:11:01.051775+08
2120	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-02-23 12:11:01.051775+08
2121	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-02-22 12:11:01.051775+08
2122	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-02-21 12:11:01.051775+08
2123	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-02-20 12:11:01.051775+08
2124	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-02-19 12:11:01.051775+08
2125	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-02-18 12:11:01.051775+08
2126	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-02-17 12:11:01.051775+08
2127	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-02-16 12:11:01.051775+08
2128	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-02-15 12:11:01.051775+08
2129	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-02-14 12:11:01.051775+08
2130	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-02-13 12:11:01.051775+08
2131	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-02-12 12:11:01.051775+08
2132	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-02-11 12:11:01.051775+08
2133	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-02-10 12:11:01.051775+08
2134	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-02-09 12:11:01.051775+08
2135	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-02-08 12:11:01.051775+08
2136	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-02-07 12:11:01.051775+08
2137	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-02-06 12:11:01.051775+08
2138	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-02-05 12:11:01.051775+08
2139	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-02-04 12:11:01.051775+08
2140	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-02-03 12:11:01.051775+08
2141	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-02-02 12:11:01.051775+08
2142	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-02-01 12:11:01.051775+08
2143	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-01-31 12:11:01.051775+08
2144	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-01-30 12:11:01.051775+08
2145	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-01-29 12:11:01.051775+08
2146	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-01-28 12:11:01.051775+08
2147	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-01-27 12:11:01.051775+08
2148	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-01-26 12:11:01.051775+08
2149	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-01-25 12:11:01.051775+08
2150	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-01-24 12:11:01.051775+08
2151	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-01-23 12:11:01.051775+08
2152	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-01-22 12:11:01.051775+08
2153	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-01-21 12:11:01.051775+08
2154	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-01-20 12:11:01.051775+08
2155	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-01-19 12:11:01.051775+08
2156	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-01-18 12:11:01.051775+08
2157	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-01-17 12:11:01.051775+08
2158	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-01-16 12:11:01.051775+08
2159	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-01-15 12:11:01.051775+08
2160	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-01-14 12:11:01.051775+08
2161	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-01-13 12:11:01.051775+08
2162	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-01-12 12:11:01.051775+08
2163	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-01-11 12:11:01.051775+08
2164	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-01-10 12:11:01.051775+08
2165	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-01-09 12:11:01.051775+08
2166	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-01-08 12:11:01.051775+08
2167	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-01-07 12:11:01.051775+08
2168	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-01-06 12:11:01.051775+08
2169	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-01-05 12:11:01.051775+08
2170	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-01-04 12:11:01.051775+08
2171	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-01-03 12:11:01.051775+08
2172	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-01-02 12:11:01.051775+08
2173	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-01-01 12:11:01.051775+08
2174	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2024-12-31 12:11:01.051775+08
2175	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2024-12-30 12:11:01.051775+08
2176	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2024-12-29 12:11:01.051775+08
2177	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2024-12-28 12:11:01.051775+08
2178	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2024-12-27 12:11:01.051775+08
2179	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2024-12-26 12:11:01.051775+08
2180	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2024-12-25 12:11:01.051775+08
2181	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2024-12-24 12:11:01.051775+08
2182	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2024-12-23 12:11:01.051775+08
2183	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2024-12-22 12:11:01.051775+08
2184	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2024-12-21 12:11:01.051775+08
2185	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2024-12-20 12:11:01.051775+08
2186	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2024-12-19 12:11:01.051775+08
2187	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2024-12-18 12:11:01.051775+08
2188	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2024-12-17 12:11:01.051775+08
2189	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2024-12-16 12:11:01.051775+08
2190	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-12-15 12:11:01.051775+08
2191	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-12-14 12:11:01.051775+08
2192	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-12-13 12:11:01.051775+08
2193	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-12-12 12:11:01.051775+08
2194	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-12-11 12:11:01.051775+08
2195	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-12-10 12:11:01.051775+08
2196	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-12-09 12:11:01.051775+08
2197	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-12-08 12:11:01.051775+08
2198	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-12-07 12:11:01.051775+08
2199	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-12-06 12:11:01.051775+08
2200	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-12-05 12:11:01.051775+08
2201	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-12-04 12:11:01.051775+08
2202	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-12-03 12:11:01.051775+08
2203	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-12-02 12:11:01.051775+08
2204	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-12-01 12:11:01.051775+08
2205	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-11-30 12:11:01.051775+08
2206	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-11-29 12:11:01.051775+08
2207	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-11-28 12:11:01.051775+08
2208	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-11-27 12:11:01.051775+08
2209	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-11-26 12:11:01.051775+08
2210	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-11-25 12:11:01.051775+08
2211	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-11-24 12:11:01.051775+08
2212	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-11-23 12:11:01.051775+08
2213	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-11-22 12:11:01.051775+08
2214	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-11-21 12:11:01.051775+08
2215	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-11-20 12:11:01.051775+08
2216	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-11-19 12:11:01.051775+08
2217	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-11-18 12:11:01.051775+08
2218	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-11-17 12:11:01.051775+08
2219	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-11-16 12:11:01.051775+08
2220	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-11-15 12:11:01.051775+08
2221	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-11-14 12:11:01.051775+08
2222	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-11-13 12:11:01.051775+08
2223	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-11-12 12:11:01.051775+08
2224	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-11-11 12:11:01.051775+08
2225	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-11-10 12:11:01.051775+08
2226	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-11-09 12:11:01.051775+08
2227	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-11-08 12:11:01.051775+08
2228	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-11-07 12:11:01.051775+08
2229	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-11-06 12:11:01.051775+08
2230	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-11-05 12:11:01.051775+08
2231	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-11-04 12:11:01.051775+08
2232	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-11-03 12:11:01.051775+08
2233	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-11-02 12:11:01.051775+08
2234	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-11-01 12:11:01.051775+08
2235	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-10-31 12:11:01.051775+08
2236	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-10-30 12:11:01.051775+08
2237	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-10-29 12:11:01.051775+08
2238	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-10-28 12:11:01.051775+08
2239	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-10-27 12:11:01.051775+08
2240	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-10-26 12:11:01.051775+08
2241	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-10-25 12:11:01.051775+08
2242	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-10-24 12:11:01.051775+08
2243	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-10-23 12:11:01.051775+08
2244	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-10-22 12:11:01.051775+08
2245	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-10-21 12:11:01.051775+08
2246	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-10-20 12:11:01.051775+08
2247	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-10-19 12:11:01.051775+08
2248	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-10-18 12:11:01.051775+08
2249	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-10-17 12:11:01.051775+08
2250	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-10-16 12:11:01.051775+08
2251	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-10-15 12:11:01.051775+08
2252	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-10-14 12:11:01.051775+08
2253	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-10-13 12:11:01.051775+08
2254	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-10-12 12:11:01.051775+08
2255	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-10-11 12:11:01.051775+08
2256	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-10-10 12:11:01.051775+08
2257	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-10-09 12:11:01.051775+08
2258	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-10-08 12:11:01.051775+08
2259	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-10-07 12:11:01.051775+08
2260	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-10-06 12:11:01.051775+08
2261	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-10-05 12:11:01.051775+08
2262	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-10-04 12:11:01.051775+08
2263	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-10-03 12:11:01.051775+08
2264	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-10-02 12:11:01.051775+08
2265	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-10-01 12:11:01.051775+08
2266	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-09-30 12:11:01.051775+08
2267	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-09-29 12:11:01.051775+08
2268	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-09-28 12:11:01.051775+08
2269	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-09-27 12:11:01.051775+08
2270	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-09-26 12:11:01.051775+08
2271	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-09-25 12:11:01.051775+08
2272	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-09-24 12:11:01.051775+08
2273	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-09-23 12:11:01.051775+08
2274	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-09-22 12:11:01.051775+08
2275	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-09-21 12:11:01.051775+08
2276	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-09-20 12:11:01.051775+08
2277	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-09-19 12:11:01.051775+08
2278	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-09-18 12:11:01.051775+08
2279	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-09-17 12:11:01.051775+08
2280	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-09-16 12:11:01.051775+08
2281	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-09-15 12:11:01.051775+08
2282	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-09-14 12:11:01.051775+08
2283	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-09-13 12:11:01.051775+08
2284	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-09-12 12:11:01.051775+08
2285	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-09-11 12:11:01.051775+08
2286	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-09-10 12:11:01.051775+08
2287	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-09-09 12:11:01.051775+08
2288	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-09-08 12:11:01.051775+08
2289	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-09-07 12:11:01.051775+08
2290	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-09-06 12:11:01.051775+08
2291	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-09-05 12:11:01.051775+08
2292	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-09-04 12:11:01.051775+08
2293	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-09-03 12:11:01.051775+08
2294	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-09-02 12:11:01.051775+08
2295	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-09-01 12:11:01.051775+08
2296	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-08-31 12:11:01.051775+08
2297	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-08-30 12:11:01.051775+08
2298	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-08-29 12:11:01.051775+08
2299	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-08-28 12:11:01.051775+08
2300	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-08-27 12:11:01.051775+08
2301	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-08-26 12:11:01.051775+08
2302	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-08-25 12:11:01.051775+08
2303	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-08-24 12:11:01.051775+08
2304	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-08-23 12:11:01.051775+08
2305	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-08-22 12:11:01.051775+08
2306	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-08-21 12:11:01.051775+08
2307	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-08-20 12:11:01.051775+08
2308	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-08-19 12:11:01.051775+08
2309	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-08-18 12:11:01.051775+08
2310	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-08-17 12:11:01.051775+08
2311	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-08-16 12:11:01.051775+08
2312	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-08-15 12:11:01.051775+08
2313	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-08-14 12:11:01.051775+08
2314	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-08-13 12:11:01.051775+08
2315	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-08-12 12:11:01.051775+08
2316	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-08-11 12:11:01.051775+08
2317	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-08-10 12:11:01.051775+08
2318	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-08-09 12:11:01.051775+08
2319	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-08-08 12:11:01.051775+08
2320	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-08-07 12:11:01.051775+08
2321	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-08-06 12:11:01.051775+08
2322	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-08-05 12:11:01.051775+08
2323	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-08-04 12:11:01.051775+08
2324	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-08-03 12:11:01.051775+08
2325	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-08-02 12:11:01.051775+08
2326	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-08-01 12:11:01.051775+08
2327	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-07-31 12:11:01.051775+08
2328	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-07-30 12:11:01.051775+08
2329	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-07-29 12:11:01.051775+08
2330	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-07-28 12:11:01.051775+08
2331	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-07-27 12:11:01.051775+08
2332	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-07-26 12:11:01.051775+08
2333	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-07-25 12:11:01.051775+08
2334	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-07-24 12:11:01.051775+08
2335	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-07-23 12:11:01.051775+08
2336	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-07-22 12:11:01.051775+08
2337	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-07-21 12:11:01.051775+08
2338	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-07-20 12:11:01.051775+08
2339	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-07-19 12:11:01.051775+08
2340	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-07-18 12:11:01.051775+08
2341	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-07-17 12:11:01.051775+08
2342	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-07-16 12:11:01.051775+08
2343	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-07-15 12:11:01.051775+08
2344	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-07-14 12:11:01.051775+08
2345	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-07-13 12:11:01.051775+08
2346	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-07-12 12:11:01.051775+08
2347	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-07-11 12:11:01.051775+08
2348	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-07-10 12:11:01.051775+08
2349	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-07-09 12:11:01.051775+08
2350	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-07-08 12:11:01.051775+08
2351	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-07-07 12:11:01.051775+08
2352	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-07-06 12:11:01.051775+08
2353	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-07-05 12:11:01.051775+08
2354	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-07-04 12:11:01.051775+08
2355	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-07-03 12:11:01.051775+08
2356	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-07-02 12:11:01.051775+08
2357	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-07-01 12:11:01.051775+08
2358	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-06-30 12:11:01.051775+08
2359	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-06-29 12:11:01.051775+08
2360	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-06-28 12:11:01.051775+08
2361	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-06-27 12:11:01.051775+08
2362	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-06-26 12:11:01.051775+08
2363	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-06-25 12:11:01.051775+08
2364	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-06-24 12:11:01.051775+08
2365	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-06-23 12:11:01.051775+08
2366	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-06-22 12:11:01.051775+08
2367	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-06-21 12:11:01.051775+08
2368	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-06-20 12:11:01.051775+08
2369	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2026-06-19 12:11:01.051775+08
2370	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-06-18 12:11:01.051775+08
2371	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2026-06-17 12:11:01.051775+08
2372	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2026-06-16 12:11:01.051775+08
2373	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2026-06-15 12:11:01.051775+08
2374	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2026-06-14 12:11:01.051775+08
2375	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2026-06-13 12:11:01.051775+08
2376	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2026-06-12 12:11:01.051775+08
2377	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2026-06-11 12:11:01.051775+08
2378	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2026-06-10 12:11:01.051775+08
2379	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-06-09 12:11:01.051775+08
2380	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2026-06-08 12:11:01.051775+08
2381	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2026-06-07 12:11:01.051775+08
2382	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2026-06-06 12:11:01.051775+08
2383	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2026-06-05 12:11:01.051775+08
2384	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2026-06-04 12:11:01.051775+08
2385	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2026-06-03 12:11:01.051775+08
2386	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2026-06-02 12:11:01.051775+08
2387	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-06-01 12:11:01.051775+08
2388	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2026-05-31 12:11:01.051775+08
2389	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2026-05-30 12:11:01.051775+08
2390	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2026-05-29 12:11:01.051775+08
2391	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2026-05-28 12:11:01.051775+08
2392	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2026-05-27 12:11:01.051775+08
2393	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2026-05-26 12:11:01.051775+08
2394	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2026-05-25 12:11:01.051775+08
2395	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2026-05-24 12:11:01.051775+08
2396	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-05-23 12:11:01.051775+08
2397	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2026-05-22 12:11:01.051775+08
2398	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2026-05-21 12:11:01.051775+08
2399	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2026-05-20 12:11:01.051775+08
2400	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2026-05-19 12:11:01.051775+08
2401	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2026-05-18 12:11:01.051775+08
2402	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2026-05-17 12:11:01.051775+08
2403	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2026-05-16 12:11:01.051775+08
2404	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-05-15 12:11:01.051775+08
2405	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2026-05-14 12:11:01.051775+08
2406	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2026-05-13 12:11:01.051775+08
2407	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2026-05-12 12:11:01.051775+08
2408	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2026-05-11 12:11:01.051775+08
2409	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2026-05-10 12:11:01.051775+08
2410	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-05-09 12:11:01.051775+08
2411	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-05-08 12:11:01.051775+08
2412	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-05-07 12:11:01.051775+08
2413	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-05-06 12:11:01.051775+08
2414	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-05-05 12:11:01.051775+08
2415	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-05-04 12:11:01.051775+08
2416	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-05-03 12:11:01.051775+08
2417	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-05-02 12:11:01.051775+08
2418	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-05-01 12:11:01.051775+08
2419	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-04-30 12:11:01.051775+08
2420	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-04-29 12:11:01.051775+08
2421	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-04-28 12:11:01.051775+08
2422	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-04-27 12:11:01.051775+08
2423	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-04-26 12:11:01.051775+08
2424	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-04-25 12:11:01.051775+08
2425	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-04-24 12:11:01.051775+08
2426	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-04-23 12:11:01.051775+08
2427	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-04-22 12:11:01.051775+08
2428	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-04-21 12:11:01.051775+08
2429	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-04-20 12:11:01.051775+08
2430	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-04-19 12:11:01.051775+08
2431	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-04-18 12:11:01.051775+08
2432	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-04-17 12:11:01.051775+08
2433	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-04-16 12:11:01.051775+08
2434	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-04-15 12:11:01.051775+08
2435	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-04-14 12:11:01.051775+08
2436	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-04-13 12:11:01.051775+08
2437	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-04-12 12:11:01.051775+08
2438	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-04-11 12:11:01.051775+08
2439	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-04-10 12:11:01.051775+08
2440	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-04-09 12:11:01.051775+08
2441	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-04-08 12:11:01.051775+08
2442	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-04-07 12:11:01.051775+08
2443	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-04-06 12:11:01.051775+08
2444	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-04-05 12:11:01.051775+08
2445	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-04-04 12:11:01.051775+08
2446	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-04-03 12:11:01.051775+08
2447	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-04-02 12:11:01.051775+08
2448	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-04-01 12:11:01.051775+08
2449	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-03-31 12:11:01.051775+08
2450	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-03-30 12:11:01.051775+08
2451	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-03-29 12:11:01.051775+08
2452	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-03-28 12:11:01.051775+08
2453	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-03-27 12:11:01.051775+08
2454	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-03-26 12:11:01.051775+08
2455	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-03-25 12:11:01.051775+08
2456	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-03-24 12:11:01.051775+08
2457	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-03-23 12:11:01.051775+08
2458	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-03-22 12:11:01.051775+08
2459	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-03-21 12:11:01.051775+08
2460	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-03-20 12:11:01.051775+08
2461	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-03-19 12:11:01.051775+08
2462	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-03-18 12:11:01.051775+08
2463	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-03-17 12:11:01.051775+08
2464	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-03-16 12:11:01.051775+08
2465	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-03-15 12:11:01.051775+08
2466	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-03-14 12:11:01.051775+08
2467	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-03-13 12:11:01.051775+08
2468	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-03-12 12:11:01.051775+08
2469	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-03-11 12:11:01.051775+08
2470	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-03-10 12:11:01.051775+08
2471	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-03-09 12:11:01.051775+08
2472	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-03-08 12:11:01.051775+08
2473	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-03-07 12:11:01.051775+08
2474	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-03-06 12:11:01.051775+08
2475	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-03-05 12:11:01.051775+08
2476	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-03-04 12:11:01.051775+08
2477	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-03-03 12:11:01.051775+08
2478	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-03-02 12:11:01.051775+08
2479	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-03-01 12:11:01.051775+08
2480	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-02-28 12:11:01.051775+08
2481	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-02-27 12:11:01.051775+08
2482	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-02-26 12:11:01.051775+08
2483	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-02-25 12:11:01.051775+08
2484	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-02-24 12:11:01.051775+08
2485	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-02-23 12:11:01.051775+08
2486	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-02-22 12:11:01.051775+08
2487	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-02-21 12:11:01.051775+08
2488	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-02-20 12:11:01.051775+08
2489	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-02-19 12:11:01.051775+08
2490	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-02-18 12:11:01.051775+08
2491	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2026-02-17 12:11:01.051775+08
2492	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2026-02-16 12:11:01.051775+08
2493	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2026-02-15 12:11:01.051775+08
2494	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2026-02-14 12:11:01.051775+08
2495	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2026-02-13 12:11:01.051775+08
2496	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2026-02-12 12:11:01.051775+08
2497	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2026-02-11 12:11:01.051775+08
2498	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-02-10 12:11:01.051775+08
2499	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2026-02-09 12:11:01.051775+08
2500	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2026-02-08 12:11:01.051775+08
2501	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2026-02-07 12:11:01.051775+08
2502	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2026-02-06 12:11:01.051775+08
2503	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2026-02-05 12:11:01.051775+08
2504	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2026-02-04 12:11:01.051775+08
2505	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2026-02-03 12:11:01.051775+08
2506	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2026-02-02 12:11:01.051775+08
2507	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2026-02-01 12:11:01.051775+08
2508	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2026-01-31 12:11:01.051775+08
2509	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2026-01-30 12:11:01.051775+08
2510	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2026-01-29 12:11:01.051775+08
2511	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2026-01-28 12:11:01.051775+08
2512	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2026-01-27 12:11:01.051775+08
2513	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2026-01-26 12:11:01.051775+08
2514	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2026-01-25 12:11:01.051775+08
2515	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-01-24 12:11:01.051775+08
2516	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2026-01-23 12:11:01.051775+08
2517	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2026-01-22 12:11:01.051775+08
2518	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2026-01-21 12:11:01.051775+08
2519	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2026-01-20 12:11:01.051775+08
2520	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2026-01-19 12:11:01.051775+08
2521	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2026-01-18 12:11:01.051775+08
2522	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2026-01-17 12:11:01.051775+08
2523	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-01-16 12:11:01.051775+08
2524	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2026-01-15 12:11:01.051775+08
2525	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2026-01-14 12:11:01.051775+08
2526	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2026-01-13 12:11:01.051775+08
2527	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2026-01-12 12:11:01.051775+08
2528	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2026-01-11 12:11:01.051775+08
2529	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2026-01-10 12:11:01.051775+08
2530	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2026-01-09 12:11:01.051775+08
2531	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2026-01-08 12:11:01.051775+08
2532	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-01-07 12:11:01.051775+08
2533	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2026-01-06 12:11:01.051775+08
2534	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2026-01-05 12:11:01.051775+08
2535	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2026-01-04 12:11:01.051775+08
2536	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2026-01-03 12:11:01.051775+08
2537	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2026-01-02 12:11:01.051775+08
2538	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2026-01-01 12:11:01.051775+08
2539	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-12-31 12:11:01.051775+08
2540	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-12-30 12:11:01.051775+08
2541	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-12-29 12:11:01.051775+08
2542	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-12-28 12:11:01.051775+08
2543	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-12-27 12:11:01.051775+08
2544	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-12-26 12:11:01.051775+08
2545	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-12-25 12:11:01.051775+08
2546	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-12-24 12:11:01.051775+08
2547	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-12-23 12:11:01.051775+08
2548	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-12-22 12:11:01.051775+08
2549	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-12-21 12:11:01.051775+08
2550	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-12-20 12:11:01.051775+08
2551	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-12-19 12:11:01.051775+08
2552	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-12-18 12:11:01.051775+08
2553	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-12-17 12:11:01.051775+08
2554	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-12-16 12:11:01.051775+08
2555	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-12-15 12:11:01.051775+08
2556	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-12-14 12:11:01.051775+08
2557	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-12-13 12:11:01.051775+08
2558	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-12-12 12:11:01.051775+08
2559	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-12-11 12:11:01.051775+08
2560	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-12-10 12:11:01.051775+08
2561	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-12-09 12:11:01.051775+08
2562	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-12-08 12:11:01.051775+08
2563	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-12-07 12:11:01.051775+08
2564	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-12-06 12:11:01.051775+08
2565	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-12-05 12:11:01.051775+08
2566	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-12-04 12:11:01.051775+08
2567	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-12-03 12:11:01.051775+08
2568	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-12-02 12:11:01.051775+08
2569	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-12-01 12:11:01.051775+08
2570	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-11-30 12:11:01.051775+08
2571	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-11-29 12:11:01.051775+08
2572	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-11-28 12:11:01.051775+08
2573	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-11-27 12:11:01.051775+08
2574	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-11-26 12:11:01.051775+08
2575	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-11-25 12:11:01.051775+08
2576	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-11-24 12:11:01.051775+08
2577	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-11-23 12:11:01.051775+08
2578	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-11-22 12:11:01.051775+08
2579	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-11-21 12:11:01.051775+08
2580	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-11-20 12:11:01.051775+08
2581	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-11-19 12:11:01.051775+08
2582	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-11-18 12:11:01.051775+08
2583	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-11-17 12:11:01.051775+08
2584	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-11-16 12:11:01.051775+08
2585	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-11-15 12:11:01.051775+08
2586	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-11-14 12:11:01.051775+08
2587	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-11-13 12:11:01.051775+08
2588	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-11-12 12:11:01.051775+08
2589	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-11-11 12:11:01.051775+08
2590	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-11-10 12:11:01.051775+08
2591	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-11-09 12:11:01.051775+08
2592	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-11-08 12:11:01.051775+08
2593	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-11-07 12:11:01.051775+08
2594	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-11-06 12:11:01.051775+08
2595	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-11-05 12:11:01.051775+08
2596	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-11-04 12:11:01.051775+08
2597	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-11-03 12:11:01.051775+08
2598	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-11-02 12:11:01.051775+08
2599	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-11-01 12:11:01.051775+08
2600	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-10-31 12:11:01.051775+08
2601	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-10-30 12:11:01.051775+08
2602	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-10-29 12:11:01.051775+08
2603	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-10-28 12:11:01.051775+08
2604	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-10-27 12:11:01.051775+08
2605	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-10-26 12:11:01.051775+08
2606	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-10-25 12:11:01.051775+08
2607	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-10-24 12:11:01.051775+08
2608	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-10-23 12:11:01.051775+08
2609	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-10-22 12:11:01.051775+08
2610	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-10-21 12:11:01.051775+08
2611	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-10-20 12:11:01.051775+08
2612	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-10-19 12:11:01.051775+08
2613	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-10-18 12:11:01.051775+08
2614	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-10-17 12:11:01.051775+08
2615	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-10-16 12:11:01.051775+08
2616	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-10-15 12:11:01.051775+08
2617	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-10-14 12:11:01.051775+08
2618	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-10-13 12:11:01.051775+08
2619	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-10-12 12:11:01.051775+08
2620	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-10-11 12:11:01.051775+08
2621	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-10-10 12:11:01.051775+08
2622	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-10-09 12:11:01.051775+08
2623	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-10-08 12:11:01.051775+08
2624	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-10-07 12:11:01.051775+08
2625	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-10-06 12:11:01.051775+08
2626	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-10-05 12:11:01.051775+08
2627	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-10-04 12:11:01.051775+08
2628	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-10-03 12:11:01.051775+08
2629	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-10-02 12:11:01.051775+08
2630	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-10-01 12:11:01.051775+08
2631	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-09-30 12:11:01.051775+08
2632	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-09-29 12:11:01.051775+08
2633	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-09-28 12:11:01.051775+08
2634	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-09-27 12:11:01.051775+08
2635	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-09-26 12:11:01.051775+08
2636	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-09-25 12:11:01.051775+08
2637	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-09-24 12:11:01.051775+08
2638	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-09-23 12:11:01.051775+08
2639	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-09-22 12:11:01.051775+08
2640	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-09-21 12:11:01.051775+08
2641	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-09-20 12:11:01.051775+08
2642	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-09-19 12:11:01.051775+08
2643	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-09-18 12:11:01.051775+08
2644	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-09-17 12:11:01.051775+08
2645	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-09-16 12:11:01.051775+08
2646	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-09-15 12:11:01.051775+08
2647	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-09-14 12:11:01.051775+08
2648	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-09-13 12:11:01.051775+08
2649	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-09-12 12:11:01.051775+08
2650	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-09-11 12:11:01.051775+08
2651	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-09-10 12:11:01.051775+08
2652	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-09-09 12:11:01.051775+08
2653	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-09-08 12:11:01.051775+08
2654	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-09-07 12:11:01.051775+08
2655	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-09-06 12:11:01.051775+08
2656	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-09-05 12:11:01.051775+08
2657	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-09-04 12:11:01.051775+08
2658	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-09-03 12:11:01.051775+08
2659	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-09-02 12:11:01.051775+08
2660	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-09-01 12:11:01.051775+08
2661	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-08-31 12:11:01.051775+08
2662	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-08-30 12:11:01.051775+08
2663	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-08-29 12:11:01.051775+08
2664	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-08-28 12:11:01.051775+08
2665	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-08-27 12:11:01.051775+08
2666	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-08-26 12:11:01.051775+08
2667	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-08-25 12:11:01.051775+08
2668	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-08-24 12:11:01.051775+08
2669	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-08-23 12:11:01.051775+08
2670	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-08-22 12:11:01.051775+08
2671	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-08-21 12:11:01.051775+08
2672	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-08-20 12:11:01.051775+08
2673	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-08-19 12:11:01.051775+08
2674	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-08-18 12:11:01.051775+08
2675	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-08-17 12:11:01.051775+08
2676	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-08-16 12:11:01.051775+08
2677	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-08-15 12:11:01.051775+08
2678	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-08-14 12:11:01.051775+08
2679	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-08-13 12:11:01.051775+08
2680	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-08-12 12:11:01.051775+08
2681	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-08-11 12:11:01.051775+08
2682	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-08-10 12:11:01.051775+08
2683	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-08-09 12:11:01.051775+08
2684	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-08-08 12:11:01.051775+08
2685	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-08-07 12:11:01.051775+08
2686	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-08-06 12:11:01.051775+08
2687	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-08-05 12:11:01.051775+08
2688	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-08-04 12:11:01.051775+08
2689	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-08-03 12:11:01.051775+08
2690	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-08-02 12:11:01.051775+08
2691	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-08-01 12:11:01.051775+08
2692	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-07-31 12:11:01.051775+08
2693	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-07-30 12:11:01.051775+08
2694	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-07-29 12:11:01.051775+08
2695	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-07-28 12:11:01.051775+08
2696	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-07-27 12:11:01.051775+08
2697	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-07-26 12:11:01.051775+08
2698	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-07-25 12:11:01.051775+08
2699	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-07-24 12:11:01.051775+08
2700	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-07-23 12:11:01.051775+08
2701	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-07-22 12:11:01.051775+08
2702	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-07-21 12:11:01.051775+08
2703	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-07-20 12:11:01.051775+08
2704	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-07-19 12:11:01.051775+08
2705	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-07-18 12:11:01.051775+08
2706	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-07-17 12:11:01.051775+08
2707	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-07-16 12:11:01.051775+08
2708	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-07-15 12:11:01.051775+08
2709	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-07-14 12:11:01.051775+08
2710	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-07-13 12:11:01.051775+08
2711	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-07-12 12:11:01.051775+08
2712	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-07-11 12:11:01.051775+08
2713	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-07-10 12:11:01.051775+08
2714	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-07-09 12:11:01.051775+08
2715	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-07-08 12:11:01.051775+08
2716	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-07-07 12:11:01.051775+08
2717	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-07-06 12:11:01.051775+08
2718	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-07-05 12:11:01.051775+08
2719	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-07-04 12:11:01.051775+08
2720	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-07-03 12:11:01.051775+08
2721	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-07-02 12:11:01.051775+08
2722	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-07-01 12:11:01.051775+08
2723	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-06-30 12:11:01.051775+08
2724	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-06-29 12:11:01.051775+08
2725	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-06-28 12:11:01.051775+08
2726	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-06-27 12:11:01.051775+08
2727	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-06-26 12:11:01.051775+08
2728	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-06-25 12:11:01.051775+08
2729	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-06-24 12:11:01.051775+08
2730	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-06-23 12:11:01.051775+08
2731	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-06-22 12:11:01.051775+08
2732	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-06-21 12:11:01.051775+08
2733	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-06-20 12:11:01.051775+08
2734	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2025-06-19 12:11:01.051775+08
2735	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2025-06-18 12:11:01.051775+08
2736	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-06-17 12:11:01.051775+08
2737	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2025-06-16 12:11:01.051775+08
2738	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2025-06-15 12:11:01.051775+08
2739	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2025-06-14 12:11:01.051775+08
2740	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2025-06-13 12:11:01.051775+08
2741	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2025-06-12 12:11:01.051775+08
2742	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2025-06-11 12:11:01.051775+08
2743	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2025-06-10 12:11:01.051775+08
2744	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-06-09 12:11:01.051775+08
2745	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2025-06-08 12:11:01.051775+08
2746	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2025-06-07 12:11:01.051775+08
2747	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2025-06-06 12:11:01.051775+08
2748	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2025-06-05 12:11:01.051775+08
2749	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2025-06-04 12:11:01.051775+08
2750	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2025-06-03 12:11:01.051775+08
2751	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2025-06-02 12:11:01.051775+08
2752	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2025-06-01 12:11:01.051775+08
2753	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-05-31 12:11:01.051775+08
2754	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2025-05-30 12:11:01.051775+08
2755	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2025-05-29 12:11:01.051775+08
2756	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2025-05-28 12:11:01.051775+08
2757	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2025-05-27 12:11:01.051775+08
2758	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2025-05-26 12:11:01.051775+08
2759	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2025-05-25 12:11:01.051775+08
2760	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2025-05-24 12:11:01.051775+08
2761	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-05-23 12:11:01.051775+08
2762	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2025-05-22 12:11:01.051775+08
2763	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2025-05-21 12:11:01.051775+08
2764	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2025-05-20 12:11:01.051775+08
2765	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2025-05-19 12:11:01.051775+08
2766	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2025-05-18 12:11:01.051775+08
2767	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2025-05-17 12:11:01.051775+08
2768	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2025-05-16 12:11:01.051775+08
2769	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2025-05-15 12:11:01.051775+08
2770	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-05-14 12:11:01.051775+08
2771	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2025-05-13 12:11:01.051775+08
2772	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2025-05-12 12:11:01.051775+08
2773	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2025-05-11 12:11:01.051775+08
2774	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2025-05-10 12:11:01.051775+08
2775	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2025-05-09 12:11:01.051775+08
2776	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2025-05-08 12:11:01.051775+08
2777	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2025-05-07 12:11:01.051775+08
2778	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-05-06 12:11:01.051775+08
2779	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2025-05-05 12:11:01.051775+08
2780	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2025-05-04 12:11:01.051775+08
2781	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2025-05-03 12:11:01.051775+08
2782	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2025-05-02 12:11:01.051775+08
2783	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2025-05-01 12:11:01.051775+08
2784	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2025-04-30 12:11:01.051775+08
2785	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2025-04-29 12:11:01.051775+08
2786	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2025-04-28 12:11:01.051775+08
2787	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-04-27 12:11:01.051775+08
2788	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2025-04-26 12:11:01.051775+08
2789	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2025-04-25 12:11:01.051775+08
2790	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2025-04-24 12:11:01.051775+08
2791	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2025-04-23 12:11:01.051775+08
2792	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2025-04-22 12:11:01.051775+08
2793	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2025-04-21 12:11:01.051775+08
2794	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2025-04-20 12:11:01.051775+08
2795	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-04-19 12:11:01.051775+08
2796	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2025-04-18 12:11:01.051775+08
2797	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2025-04-17 12:11:01.051775+08
2798	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2025-04-16 12:11:01.051775+08
2799	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2025-04-15 12:11:01.051775+08
2800	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2025-04-14 12:11:01.051775+08
2801	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2025-04-13 12:11:01.051775+08
2802	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2025-04-12 12:11:01.051775+08
2803	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2025-04-11 12:11:01.051775+08
2804	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2025-04-10 12:11:01.051775+08
2805	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2025-04-09 12:11:01.051775+08
2806	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2025-04-08 12:11:01.051775+08
2807	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2025-04-07 12:11:01.051775+08
2808	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2025-04-06 12:11:01.051775+08
2809	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2025-04-05 12:11:01.051775+08
2810	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2025-04-04 12:11:01.051775+08
2811	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2025-04-03 12:11:01.051775+08
2812	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-04-02 12:11:01.051775+08
2813	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2025-04-01 12:11:01.051775+08
2814	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2025-03-31 12:11:01.051775+08
2815	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2025-03-30 12:11:01.051775+08
2816	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2025-03-29 12:11:01.051775+08
2817	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2025-03-28 12:11:01.051775+08
2818	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2025-03-27 12:11:01.051775+08
2819	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2025-03-26 12:11:01.051775+08
2820	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2025-03-25 12:11:01.051775+08
2821	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2025-03-24 12:11:01.051775+08
2822	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2025-03-23 12:11:01.051775+08
2823	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2025-03-22 12:11:01.051775+08
2824	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2025-03-21 12:11:01.051775+08
2825	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2025-03-20 12:11:01.051775+08
2826	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2025-03-19 12:11:01.051775+08
2827	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2025-03-18 12:11:01.051775+08
2828	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2025-03-17 12:11:01.051775+08
2829	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-03-16 12:11:01.051775+08
2830	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2025-03-15 12:11:01.051775+08
2831	10	1	\N	stock_in	100.000	22.0000	\N	\N	\N	\N	2025-03-14 12:11:01.051775+08
2832	11	1	\N	stock_in	150.000	45.0000	\N	\N	\N	\N	2025-03-13 12:11:01.051775+08
2833	12	1	\N	stock_in	200.000	0.3500	\N	\N	\N	\N	2025-03-12 12:11:01.051775+08
2834	13	1	\N	stock_in	250.000	6.0000	\N	\N	\N	\N	2025-03-11 12:11:01.051775+08
2835	14	1	\N	stock_in	300.000	0.1000	\N	\N	\N	\N	2025-03-10 12:11:01.051775+08
2836	15	1	\N	stock_in	350.000	0.3000	\N	\N	\N	\N	2025-03-09 12:11:01.051775+08
2837	16	1	\N	stock_in	400.000	0.5000	\N	\N	\N	\N	2025-03-08 12:11:01.051775+08
2838	17	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2025-03-07 12:11:01.051775+08
2839	1	1	\N	stock_in	500.000	0.8000	\N	\N	\N	\N	2025-03-06 12:11:01.051775+08
2840	2	1	\N	stock_in	50.000	0.0800	\N	\N	\N	\N	2025-03-05 12:11:01.051775+08
2841	3	1	\N	stock_in	100.000	0.2000	\N	\N	\N	\N	2025-03-04 12:11:01.051775+08
2842	4	1	\N	stock_in	150.000	0.0600	\N	\N	\N	\N	2025-03-03 12:11:01.051775+08
2843	5	1	\N	stock_in	200.000	0.1200	\N	\N	\N	\N	2025-03-02 12:11:01.051775+08
2844	6	1	\N	stock_in	250.000	2.5000	\N	\N	\N	\N	2025-03-01 12:11:01.051775+08
2845	7	1	\N	stock_in	300.000	0.4000	\N	\N	\N	\N	2025-02-28 12:11:01.051775+08
2846	8	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2025-02-27 12:11:01.051775+08
2847	9	1	\N	stock_in	400.000	28.0000	\N	\N	\N	\N	2025-02-26 12:11:01.051775+08
2848	10	1	\N	stock_in	450.000	22.0000	\N	\N	\N	\N	2025-02-25 12:11:01.051775+08
2849	11	1	\N	stock_in	500.000	45.0000	\N	\N	\N	\N	2025-02-24 12:11:01.051775+08
2850	12	1	\N	stock_in	50.000	0.3500	\N	\N	\N	\N	2025-02-23 12:11:01.051775+08
2851	13	1	\N	stock_in	100.000	6.0000	\N	\N	\N	\N	2025-02-22 12:11:01.051775+08
2852	14	1	\N	stock_in	150.000	0.1000	\N	\N	\N	\N	2025-02-21 12:11:01.051775+08
2853	15	1	\N	stock_in	200.000	0.3000	\N	\N	\N	\N	2025-02-20 12:11:01.051775+08
2854	16	1	\N	stock_in	250.000	0.5000	\N	\N	\N	\N	2025-02-19 12:11:01.051775+08
2855	17	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2025-02-18 12:11:01.051775+08
2856	1	1	\N	stock_in	350.000	0.8000	\N	\N	\N	\N	2025-02-17 12:11:01.051775+08
2857	2	1	\N	stock_in	400.000	0.0800	\N	\N	\N	\N	2025-02-16 12:11:01.051775+08
2858	3	1	\N	stock_in	450.000	0.2000	\N	\N	\N	\N	2025-02-15 12:11:01.051775+08
2859	4	1	\N	stock_in	500.000	0.0600	\N	\N	\N	\N	2025-02-14 12:11:01.051775+08
2860	5	1	\N	stock_in	50.000	0.1200	\N	\N	\N	\N	2025-02-13 12:11:01.051775+08
2861	6	1	\N	stock_in	100.000	2.5000	\N	\N	\N	\N	2025-02-12 12:11:01.051775+08
2862	7	1	\N	stock_in	150.000	0.4000	\N	\N	\N	\N	2025-02-11 12:11:01.051775+08
2863	8	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2025-02-10 12:11:01.051775+08
2864	9	1	\N	stock_in	250.000	28.0000	\N	\N	\N	\N	2025-02-09 12:11:01.051775+08
2865	10	1	\N	stock_in	300.000	22.0000	\N	\N	\N	\N	2025-02-08 12:11:01.051775+08
2866	11	1	\N	stock_in	350.000	45.0000	\N	\N	\N	\N	2025-02-07 12:11:01.051775+08
2867	12	1	\N	stock_in	400.000	0.3500	\N	\N	\N	\N	2025-02-06 12:11:01.051775+08
2868	13	1	\N	stock_in	450.000	6.0000	\N	\N	\N	\N	2025-02-05 12:11:01.051775+08
2869	14	1	\N	stock_in	500.000	0.1000	\N	\N	\N	\N	2025-02-04 12:11:01.051775+08
2870	15	1	\N	stock_in	50.000	0.3000	\N	\N	\N	\N	2025-02-03 12:11:01.051775+08
2871	16	1	\N	stock_in	100.000	0.5000	\N	\N	\N	\N	2025-02-02 12:11:01.051775+08
2872	17	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2025-02-01 12:11:01.051775+08
2873	1	1	\N	stock_in	200.000	0.8000	\N	\N	\N	\N	2025-01-31 12:11:01.051775+08
2874	2	1	\N	stock_in	250.000	0.0800	\N	\N	\N	\N	2025-01-30 12:11:01.051775+08
2875	3	1	\N	stock_in	300.000	0.2000	\N	\N	\N	\N	2025-01-29 12:11:01.051775+08
2876	4	1	\N	stock_in	350.000	0.0600	\N	\N	\N	\N	2025-01-28 12:11:01.051775+08
2877	5	1	\N	stock_in	400.000	0.1200	\N	\N	\N	\N	2025-01-27 12:11:01.051775+08
2878	6	1	\N	stock_in	450.000	2.5000	\N	\N	\N	\N	2025-01-26 12:11:01.051775+08
2879	7	1	\N	stock_in	500.000	0.4000	\N	\N	\N	\N	2025-01-25 12:11:01.051775+08
2880	8	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2025-01-24 12:11:01.051775+08
2881	9	1	\N	stock_in	100.000	28.0000	\N	\N	\N	\N	2025-01-23 12:11:01.051775+08
2882	10	1	\N	stock_in	150.000	22.0000	\N	\N	\N	\N	2025-01-22 12:11:01.051775+08
2883	11	1	\N	stock_in	200.000	45.0000	\N	\N	\N	\N	2025-01-21 12:11:01.051775+08
2884	12	1	\N	stock_in	250.000	0.3500	\N	\N	\N	\N	2025-01-20 12:11:01.051775+08
2885	13	1	\N	stock_in	300.000	6.0000	\N	\N	\N	\N	2025-01-19 12:11:01.051775+08
2886	14	1	\N	stock_in	350.000	0.1000	\N	\N	\N	\N	2025-01-18 12:11:01.051775+08
2887	15	1	\N	stock_in	400.000	0.3000	\N	\N	\N	\N	2025-01-17 12:11:01.051775+08
2888	16	1	\N	stock_in	450.000	0.5000	\N	\N	\N	\N	2025-01-16 12:11:01.051775+08
2889	17	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2025-01-15 12:11:01.051775+08
2890	1	1	\N	stock_in	50.000	0.8000	\N	\N	\N	\N	2025-01-14 12:11:01.051775+08
2891	2	1	\N	stock_in	100.000	0.0800	\N	\N	\N	\N	2025-01-13 12:11:01.051775+08
2892	3	1	\N	stock_in	150.000	0.2000	\N	\N	\N	\N	2025-01-12 12:11:01.051775+08
2893	4	1	\N	stock_in	200.000	0.0600	\N	\N	\N	\N	2025-01-11 12:11:01.051775+08
2894	5	1	\N	stock_in	250.000	0.1200	\N	\N	\N	\N	2025-01-10 12:11:01.051775+08
2895	6	1	\N	stock_in	300.000	2.5000	\N	\N	\N	\N	2025-01-09 12:11:01.051775+08
2896	7	1	\N	stock_in	350.000	0.4000	\N	\N	\N	\N	2025-01-08 12:11:01.051775+08
2897	8	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2025-01-07 12:11:01.051775+08
2898	9	1	\N	stock_in	450.000	28.0000	\N	\N	\N	\N	2025-01-06 12:11:01.051775+08
2899	10	1	\N	stock_in	500.000	22.0000	\N	\N	\N	\N	2025-01-05 12:11:01.051775+08
2900	11	1	\N	stock_in	50.000	45.0000	\N	\N	\N	\N	2025-01-04 12:11:01.051775+08
2901	12	1	\N	stock_in	100.000	0.3500	\N	\N	\N	\N	2025-01-03 12:11:01.051775+08
2902	13	1	\N	stock_in	150.000	6.0000	\N	\N	\N	\N	2025-01-02 12:11:01.051775+08
2903	14	1	\N	stock_in	200.000	0.1000	\N	\N	\N	\N	2025-01-01 12:11:01.051775+08
2904	15	1	\N	stock_in	250.000	0.3000	\N	\N	\N	\N	2024-12-31 12:11:01.051775+08
2905	16	1	\N	stock_in	300.000	0.5000	\N	\N	\N	\N	2024-12-30 12:11:01.051775+08
2906	17	1	\N	stock_in	350.000	0.0400	\N	\N	\N	\N	2024-12-29 12:11:01.051775+08
2907	1	1	\N	stock_in	400.000	0.8000	\N	\N	\N	\N	2024-12-28 12:11:01.051775+08
2908	2	1	\N	stock_in	450.000	0.0800	\N	\N	\N	\N	2024-12-27 12:11:01.051775+08
2909	3	1	\N	stock_in	500.000	0.2000	\N	\N	\N	\N	2024-12-26 12:11:01.051775+08
2910	4	1	\N	stock_in	50.000	0.0600	\N	\N	\N	\N	2024-12-25 12:11:01.051775+08
2911	5	1	\N	stock_in	100.000	0.1200	\N	\N	\N	\N	2024-12-24 12:11:01.051775+08
2912	6	1	\N	stock_in	150.000	2.5000	\N	\N	\N	\N	2024-12-23 12:11:01.051775+08
2913	7	1	\N	stock_in	200.000	0.4000	\N	\N	\N	\N	2024-12-22 12:11:01.051775+08
2914	8	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2024-12-21 12:11:01.051775+08
2915	9	1	\N	stock_in	300.000	28.0000	\N	\N	\N	\N	2024-12-20 12:11:01.051775+08
2916	10	1	\N	stock_in	350.000	22.0000	\N	\N	\N	\N	2024-12-19 12:11:01.051775+08
2917	11	1	\N	stock_in	400.000	45.0000	\N	\N	\N	\N	2024-12-18 12:11:01.051775+08
2918	12	1	\N	stock_in	450.000	0.3500	\N	\N	\N	\N	2024-12-17 12:11:01.051775+08
2919	13	1	\N	stock_in	500.000	6.0000	\N	\N	\N	\N	2024-12-16 12:11:01.051775+08
2920	14	1	\N	stock_in	50.000	0.1000	\N	\N	\N	\N	2026-12-15 12:11:01.051775+08
2921	15	1	\N	stock_in	100.000	0.3000	\N	\N	\N	\N	2026-12-14 12:11:01.051775+08
2922	16	1	\N	stock_in	150.000	0.5000	\N	\N	\N	\N	2026-12-13 12:11:01.051775+08
2923	17	1	\N	stock_in	200.000	0.0400	\N	\N	\N	\N	2026-12-12 12:11:01.051775+08
2924	1	1	\N	stock_in	250.000	0.8000	\N	\N	\N	\N	2026-12-11 12:11:01.051775+08
2925	2	1	\N	stock_in	300.000	0.0800	\N	\N	\N	\N	2026-12-10 12:11:01.051775+08
2926	3	1	\N	stock_in	350.000	0.2000	\N	\N	\N	\N	2026-12-09 12:11:01.051775+08
2927	4	1	\N	stock_in	400.000	0.0600	\N	\N	\N	\N	2026-12-08 12:11:01.051775+08
2928	5	1	\N	stock_in	450.000	0.1200	\N	\N	\N	\N	2026-12-07 12:11:01.051775+08
2929	6	1	\N	stock_in	500.000	2.5000	\N	\N	\N	\N	2026-12-06 12:11:01.051775+08
2930	7	1	\N	stock_in	50.000	0.4000	\N	\N	\N	\N	2026-12-05 12:11:01.051775+08
2931	8	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-12-04 12:11:01.051775+08
2932	9	1	\N	stock_in	150.000	28.0000	\N	\N	\N	\N	2026-12-03 12:11:01.051775+08
2933	10	1	\N	stock_in	200.000	22.0000	\N	\N	\N	\N	2026-12-02 12:11:01.051775+08
2934	11	1	\N	stock_in	250.000	45.0000	\N	\N	\N	\N	2026-12-01 12:11:01.051775+08
2935	12	1	\N	stock_in	300.000	0.3500	\N	\N	\N	\N	2026-11-30 12:11:01.051775+08
2936	13	1	\N	stock_in	350.000	6.0000	\N	\N	\N	\N	2026-11-29 12:11:01.051775+08
2937	14	1	\N	stock_in	400.000	0.1000	\N	\N	\N	\N	2026-11-28 12:11:01.051775+08
2938	15	1	\N	stock_in	450.000	0.3000	\N	\N	\N	\N	2026-11-27 12:11:01.051775+08
2939	16	1	\N	stock_in	500.000	0.5000	\N	\N	\N	\N	2026-11-26 12:11:01.051775+08
2940	17	1	\N	stock_in	50.000	0.0400	\N	\N	\N	\N	2026-11-25 12:11:01.051775+08
2941	1	1	\N	stock_in	100.000	0.8000	\N	\N	\N	\N	2026-11-24 12:11:01.051775+08
2942	2	1	\N	stock_in	150.000	0.0800	\N	\N	\N	\N	2026-11-23 12:11:01.051775+08
2943	3	1	\N	stock_in	200.000	0.2000	\N	\N	\N	\N	2026-11-22 12:11:01.051775+08
2944	4	1	\N	stock_in	250.000	0.0600	\N	\N	\N	\N	2026-11-21 12:11:01.051775+08
2945	5	1	\N	stock_in	300.000	0.1200	\N	\N	\N	\N	2026-11-20 12:11:01.051775+08
2946	6	1	\N	stock_in	350.000	2.5000	\N	\N	\N	\N	2026-11-19 12:11:01.051775+08
2947	7	1	\N	stock_in	400.000	0.4000	\N	\N	\N	\N	2026-11-18 12:11:01.051775+08
2948	8	1	\N	stock_in	450.000	0.0400	\N	\N	\N	\N	2026-11-17 12:11:01.051775+08
2949	9	1	\N	stock_in	500.000	28.0000	\N	\N	\N	\N	2026-11-16 12:11:01.051775+08
2950	10	1	\N	stock_in	50.000	22.0000	\N	\N	\N	\N	2026-11-15 12:11:01.051775+08
2951	11	1	\N	stock_in	100.000	45.0000	\N	\N	\N	\N	2026-11-14 12:11:01.051775+08
2952	12	1	\N	stock_in	150.000	0.3500	\N	\N	\N	\N	2026-11-13 12:11:01.051775+08
2953	13	1	\N	stock_in	200.000	6.0000	\N	\N	\N	\N	2026-11-12 12:11:01.051775+08
2954	14	1	\N	stock_in	250.000	0.1000	\N	\N	\N	\N	2026-11-11 12:11:01.051775+08
2955	15	1	\N	stock_in	300.000	0.3000	\N	\N	\N	\N	2026-11-10 12:11:01.051775+08
2956	16	1	\N	stock_in	350.000	0.5000	\N	\N	\N	\N	2026-11-09 12:11:01.051775+08
2957	17	1	\N	stock_in	400.000	0.0400	\N	\N	\N	\N	2026-11-08 12:11:01.051775+08
2958	1	1	\N	stock_in	450.000	0.8000	\N	\N	\N	\N	2026-11-07 12:11:01.051775+08
2959	2	1	\N	stock_in	500.000	0.0800	\N	\N	\N	\N	2026-11-06 12:11:01.051775+08
2960	3	1	\N	stock_in	50.000	0.2000	\N	\N	\N	\N	2026-11-05 12:11:01.051775+08
2961	4	1	\N	stock_in	100.000	0.0600	\N	\N	\N	\N	2026-11-04 12:11:01.051775+08
2962	5	1	\N	stock_in	150.000	0.1200	\N	\N	\N	\N	2026-11-03 12:11:01.051775+08
2963	6	1	\N	stock_in	200.000	2.5000	\N	\N	\N	\N	2026-11-02 12:11:01.051775+08
2964	7	1	\N	stock_in	250.000	0.4000	\N	\N	\N	\N	2026-11-01 12:11:01.051775+08
2965	8	1	\N	stock_in	300.000	0.0400	\N	\N	\N	\N	2026-10-31 12:11:01.051775+08
2966	9	1	\N	stock_in	350.000	28.0000	\N	\N	\N	\N	2026-10-30 12:11:01.051775+08
2967	10	1	\N	stock_in	400.000	22.0000	\N	\N	\N	\N	2026-10-29 12:11:01.051775+08
2968	11	1	\N	stock_in	450.000	45.0000	\N	\N	\N	\N	2026-10-28 12:11:01.051775+08
2969	12	1	\N	stock_in	500.000	0.3500	\N	\N	\N	\N	2026-10-27 12:11:01.051775+08
2970	13	1	\N	stock_in	50.000	6.0000	\N	\N	\N	\N	2026-10-26 12:11:01.051775+08
2971	14	1	\N	stock_in	100.000	0.1000	\N	\N	\N	\N	2026-10-25 12:11:01.051775+08
2972	15	1	\N	stock_in	150.000	0.3000	\N	\N	\N	\N	2026-10-24 12:11:01.051775+08
2973	16	1	\N	stock_in	200.000	0.5000	\N	\N	\N	\N	2026-10-23 12:11:01.051775+08
2974	17	1	\N	stock_in	250.000	0.0400	\N	\N	\N	\N	2026-10-22 12:11:01.051775+08
2975	1	1	\N	stock_in	300.000	0.8000	\N	\N	\N	\N	2026-10-21 12:11:01.051775+08
2976	2	1	\N	stock_in	350.000	0.0800	\N	\N	\N	\N	2026-10-20 12:11:01.051775+08
2977	3	1	\N	stock_in	400.000	0.2000	\N	\N	\N	\N	2026-10-19 12:11:01.051775+08
2978	4	1	\N	stock_in	450.000	0.0600	\N	\N	\N	\N	2026-10-18 12:11:01.051775+08
2979	5	1	\N	stock_in	500.000	0.1200	\N	\N	\N	\N	2026-10-17 12:11:01.051775+08
2980	6	1	\N	stock_in	50.000	2.5000	\N	\N	\N	\N	2026-10-16 12:11:01.051775+08
2981	7	1	\N	stock_in	100.000	0.4000	\N	\N	\N	\N	2026-10-15 12:11:01.051775+08
2982	8	1	\N	stock_in	150.000	0.0400	\N	\N	\N	\N	2026-10-14 12:11:01.051775+08
2983	9	1	\N	stock_in	200.000	28.0000	\N	\N	\N	\N	2026-10-13 12:11:01.051775+08
2984	10	1	\N	stock_in	250.000	22.0000	\N	\N	\N	\N	2026-10-12 12:11:01.051775+08
2985	11	1	\N	stock_in	300.000	45.0000	\N	\N	\N	\N	2026-10-11 12:11:01.051775+08
2986	12	1	\N	stock_in	350.000	0.3500	\N	\N	\N	\N	2026-10-10 12:11:01.051775+08
2987	13	1	\N	stock_in	400.000	6.0000	\N	\N	\N	\N	2026-10-09 12:11:01.051775+08
2988	14	1	\N	stock_in	450.000	0.1000	\N	\N	\N	\N	2026-10-08 12:11:01.051775+08
2989	15	1	\N	stock_in	500.000	0.3000	\N	\N	\N	\N	2026-10-07 12:11:01.051775+08
2990	16	1	\N	stock_in	50.000	0.5000	\N	\N	\N	\N	2026-10-06 12:11:01.051775+08
2991	17	1	\N	stock_in	100.000	0.0400	\N	\N	\N	\N	2026-10-05 12:11:01.051775+08
2992	1	1	\N	stock_in	150.000	0.8000	\N	\N	\N	\N	2026-10-04 12:11:01.051775+08
2993	2	1	\N	stock_in	200.000	0.0800	\N	\N	\N	\N	2026-10-03 12:11:01.051775+08
2994	3	1	\N	stock_in	250.000	0.2000	\N	\N	\N	\N	2026-10-02 12:11:01.051775+08
2995	4	1	\N	stock_in	300.000	0.0600	\N	\N	\N	\N	2026-10-01 12:11:01.051775+08
2996	5	1	\N	stock_in	350.000	0.1200	\N	\N	\N	\N	2026-09-30 12:11:01.051775+08
2997	6	1	\N	stock_in	400.000	2.5000	\N	\N	\N	\N	2026-09-29 12:11:01.051775+08
2998	7	1	\N	stock_in	450.000	0.4000	\N	\N	\N	\N	2026-09-28 12:11:01.051775+08
2999	8	1	\N	stock_in	500.000	0.0400	\N	\N	\N	\N	2026-09-27 12:11:01.051775+08
3000	9	1	\N	stock_in	50.000	28.0000	\N	\N	\N	\N	2026-09-26 12:11:01.051775+08
3001	1	2	301	usage	-18.000	\N	\N	\N	\N	\N	2026-12-15 12:38:35.165108+08
3034	2	2	334	usage	-150.000	\N	\N	\N	\N	\N	2026-12-15 12:55:15.309289+08
3035	1	2	334	usage	-18.000	\N	\N	\N	\N	\N	2026-12-15 12:55:15.309289+08
\.


--
-- TOC entry 5362 (class 0 OID 17094)
-- Dependencies: 227
-- Data for Name: menu_items; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.menu_items (item_id, category_id, item_name, price, is_available) FROM stdin;
1	1	Espresso	90.00	t
2	1	Americano	110.00	t
3	1	Cafe Latte	130.00	t
4	1	Cappuccino	130.00	t
5	1	Spanish Latte	150.00	t
6	1	Caramel Macchiato	160.00	t
7	2	Matcha Latte	150.00	t
8	2	Hot Chocolate	130.00	t
9	2	Iced Tea	90.00	t
10	3	Croissant	95.00	t
11	3	Blueberry Muffin	85.00	t
12	3	Cheesecake Slice	140.00	t
13	4	Chicken Sandwich	180.00	t
14	4	Tuna Pasta	210.00	t
15	4	Beef Rice Bowl	230.00	t
\.


--
-- TOC entry 5375 (class 0 OID 17275)
-- Dependencies: 240
-- Data for Name: order_item_addons; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.order_item_addons (order_item_addon_id, order_item_id, addon_id, quantity, unit_price) FROM stdin;
1	896	2	1	40.00
2	897	3	1	25.00
3	895	5	1	40.00
4	898	9	1	15.00
\.


--
-- TOC entry 5373 (class 0 OID 17250)
-- Dependencies: 238
-- Data for Name: order_items; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.order_items (order_item_id, order_id, item_id, quantity, unit_price, customization, line_total) FROM stdin;
896	299	5	2	150.00	\N	380.00
897	299	3	3	130.00	\N	465.00
895	299	7	1	150.00	\N	190.00
898	300	14	2	210.00	\N	450.00
899	301	1	1	90.00	\N	90.00
932	334	4	1	130.00	\N	130.00
\.


--
-- TOC entry 5371 (class 0 OID 17203)
-- Dependencies: 236
-- Data for Name: orders; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.orders (order_id, client_uuid, order_no, user_id, discount_id, order_type, status, is_offline, voided_by_user_id, void_reason, voided_at, discount_amount, total_amount, created_at, synced_at) FROM stdin;
1	02c0faec-bfa4-4c23-919b-e7b1c464d9b5	241215-0000001	3	\N	dine_in	completed	f	\N	\N	\N	0.00	310.00	2024-12-15 14:10:02.547479+08	\N
2	696cd87a-2148-4229-b534-16a523da6d68	241217-0000002	2	\N	takeout	completed	f	\N	\N	\N	0.00	240.00	2024-12-17 17:48:12.098055+08	\N
3	a3d54801-1ade-459f-9ca4-2cedfacb7f58	241219-0000003	3	\N	dine_in	completed	f	\N	\N	\N	0.00	390.00	2024-12-19 15:28:33.237081+08	\N
4	69212428-d07b-4ede-ac4c-88c19a8ee486	241222-0000004	2	\N	dine_in	completed	f	\N	\N	\N	0.00	310.00	2024-12-22 10:26:30.652378+08	\N
5	79615ce2-1c04-47de-87b7-0c599b52f724	241224-0000005	3	\N	takeout	completed	f	\N	\N	\N	0.00	210.00	2024-12-24 09:59:03.82085+08	\N
6	452f1eac-05de-4553-a880-1a2f79dfa362	241227-0000006	2	\N	dine_in	completed	f	\N	\N	\N	0.00	380.00	2024-12-27 15:26:08.069216+08	\N
7	6df49baf-0b5a-4e0d-8859-b6ed5ac5f425	241229-0000007	3	\N	takeout	completed	f	\N	\N	\N	0.00	110.00	2024-12-29 13:47:14.744923+08	\N
8	26026329-6836-47b3-9b81-49a9387f62a8	250101-0000008	2	\N	takeout	completed	f	\N	\N	\N	0.00	410.00	2025-01-01 11:32:21.397898+08	\N
9	df9905dd-ea34-424b-b126-7681d63ea86c	250103-0000009	3	\N	dine_in	completed	f	\N	\N	\N	0.00	210.00	2025-01-03 19:48:16.359754+08	\N
10	e23b3d73-d1b0-43ce-933c-e75b6d9ce8da	250105-0000010	2	\N	takeout	completed	f	\N	\N	\N	0.00	440.00	2025-01-05 16:53:45.914156+08	\N
11	1d59ce7d-2e61-47a9-aec0-8da40e4d5216	250108-0000011	3	\N	takeout	completed	f	\N	\N	\N	0.00	160.00	2025-01-08 09:40:32.395858+08	\N
12	937ac4a7-6d22-406a-8f18-d6fc9070c276	250110-0000012	2	\N	dine_in	completed	f	\N	\N	\N	0.00	450.00	2025-01-10 16:21:31.504884+08	\N
13	d38d48db-1e7e-41a6-9913-ecf4b886cfa3	250113-0000013	3	\N	takeout	completed	f	\N	\N	\N	0.00	480.00	2025-01-13 14:28:33.301444+08	\N
14	1f42eee1-3689-4e3b-8501-996a0935b4bb	250115-0000014	2	\N	dine_in	completed	f	\N	\N	\N	0.00	280.00	2025-01-15 19:09:18.681355+08	\N
15	48fe8eb6-ec65-4373-a1e6-ed49b89d9b53	250118-0000015	3	\N	dine_in	completed	f	\N	\N	\N	0.00	250.00	2025-01-18 14:45:46.140606+08	\N
16	5e914639-7592-4538-bd24-f22102621fad	250120-0000016	2	\N	dine_in	completed	f	\N	\N	\N	0.00	320.00	2025-01-20 08:13:55.440917+08	\N
17	2913ac9b-2acd-4544-b2a3-064b81e8353f	250122-0000017	3	\N	dine_in	completed	f	\N	\N	\N	0.00	380.00	2025-01-22 19:02:12.739281+08	\N
18	eeb4b4a2-273e-4699-adb6-30ee43c857be	250125-0000018	2	\N	dine_in	completed	f	\N	\N	\N	0.00	310.00	2025-01-25 11:26:03.799729+08	\N
19	7cdfdedc-e825-4793-bb89-e21465dd1e87	250127-0000019	3	\N	dine_in	completed	f	\N	\N	\N	0.00	290.00	2025-01-27 10:54:34.771073+08	\N
20	39ae225e-3a16-4f86-bfb8-25e7c6c06b44	250130-0000020	2	\N	dine_in	completed	f	\N	\N	\N	0.00	550.00	2025-01-30 13:18:01.945948+08	\N
21	da1ea21c-587a-4698-b3e2-dace1baab4fe	250201-0000021	3	\N	dine_in	completed	f	\N	\N	\N	0.00	680.00	2025-02-01 15:46:03.656635+08	\N
22	248b18fc-1d06-473e-b291-d85d4661836e	250204-0000022	2	\N	takeout	completed	f	\N	\N	\N	0.00	450.00	2025-02-04 10:22:16.637899+08	\N
23	26f4026b-f502-4792-9aad-a90effc24ca7	250206-0000023	3	\N	dine_in	completed	f	\N	\N	\N	0.00	510.00	2025-02-06 17:17:42.192912+08	\N
24	1b6a9607-7201-4177-b904-a2afbed4aa85	250208-0000024	2	\N	takeout	completed	f	\N	\N	\N	0.00	100.00	2025-02-08 17:01:07.31764+08	\N
25	cb3724dc-6bca-40d0-8554-198339cb4b9b	250211-0000025	3	\N	dine_in	completed	f	\N	\N	\N	0.00	310.00	2025-02-11 15:17:57.787575+08	\N
26	5f72b400-0f84-4686-9d59-f7f2ce1cba95	250213-0000026	2	\N	takeout	completed	f	\N	\N	\N	0.00	430.00	2025-02-13 19:22:55.299071+08	\N
27	e2373639-292a-426e-ac40-218118f17b9f	250216-0000027	3	\N	dine_in	completed	f	\N	\N	\N	0.00	340.00	2025-02-16 16:43:55.542899+08	\N
28	ff6d9758-db4d-4cbe-84d7-a79f2cf38473	250218-0000028	2	1	dine_in	completed	f	\N	\N	\N	64.00	576.00	2025-02-18 17:29:08.425457+08	\N
29	1c6be4fa-f7de-488b-9b06-b6a4a14331bd	250221-0000029	3	1	takeout	completed	f	\N	\N	\N	32.00	288.00	2025-02-21 13:07:44.678997+08	\N
30	f486343a-d34a-49ae-8454-2a1f8e8a86d9	250223-0000030	2	\N	dine_in	completed	f	\N	\N	\N	0.00	170.00	2025-02-23 18:39:05.406455+08	\N
31	08c61ff1-4a21-436c-ac86-c9bc435a3296	250226-0000031	3	\N	dine_in	completed	f	\N	\N	\N	0.00	490.00	2025-02-26 18:57:38.737376+08	\N
32	def2898d-27ef-4518-afcd-a0660db6e2aa	250228-0000032	2	\N	dine_in	completed	f	\N	\N	\N	0.00	450.00	2025-02-28 07:29:38.959556+08	\N
33	3857c0d4-7154-4681-aed4-5555c95cbce3	250302-0000033	3	\N	dine_in	completed	f	\N	\N	\N	0.00	530.00	2025-03-02 16:33:32.88144+08	\N
34	86dd1c57-c42e-45bb-8b59-99bae546402d	250305-0000034	2	\N	takeout	completed	f	\N	\N	\N	0.00	380.00	2025-03-05 16:19:08.871775+08	\N
35	728a18c5-55b0-4b5a-b6de-7da8d3aadd7b	250307-0000035	3	\N	dine_in	completed	f	\N	\N	\N	0.00	90.00	2025-03-07 14:10:34.991606+08	\N
36	50b6955f-431b-4242-a3a3-2c261b5f7fa1	250310-0000036	2	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2025-03-10 19:16:07.237266+08	\N
37	d1ce966c-f99b-47d7-ab38-398c29b822d8	250312-0000037	3	\N	takeout	completed	f	\N	\N	\N	0.00	270.00	2025-03-12 20:35:36.605847+08	\N
38	a8388e0a-0b6a-465f-b9d0-3c2ae705c359	250315-0000038	2	\N	dine_in	completed	f	\N	\N	\N	0.00	300.00	2025-03-15 15:21:34.16524+08	\N
39	4c2414f4-cb54-4517-a15c-8ed56b1ceb74	250317-0000039	3	\N	dine_in	completed	f	\N	\N	\N	0.00	600.00	2025-03-17 07:52:53.944908+08	\N
40	b7b1b5ee-c29e-4e38-aad7-fd5fec228597	250319-0000040	2	\N	takeout	completed	f	\N	\N	\N	0.00	600.00	2025-03-19 19:25:20.85371+08	\N
41	28c17cc1-3a08-4a98-a6ad-52c5102a5c29	250322-0000041	3	\N	dine_in	completed	f	\N	\N	\N	0.00	340.00	2025-03-22 16:19:24.0108+08	\N
42	e0c59f20-be52-4ecf-9902-75af34966398	250324-0000042	2	\N	takeout	completed	f	\N	\N	\N	0.00	560.00	2025-03-24 11:20:34.630708+08	\N
43	4b65df4d-fc65-4a0f-933b-a4cba0bcca75	250327-0000043	3	\N	takeout	completed	f	\N	\N	\N	0.00	230.00	2025-03-27 08:07:57.591398+08	\N
44	09be1d19-d74c-4029-9093-0af880423fb5	250329-0000044	2	\N	dine_in	completed	f	\N	\N	\N	0.00	550.00	2025-03-29 11:11:39.287025+08	\N
45	3dbce4c5-e764-4319-b195-f645fbf128ac	250401-0000045	3	\N	dine_in	completed	f	\N	\N	\N	0.00	680.00	2025-04-01 18:13:55.569985+08	\N
46	ff50b84a-3fb9-45a0-a147-68807adb60f5	250403-0000046	2	\N	takeout	completed	f	\N	\N	\N	0.00	270.00	2025-04-03 13:19:22.848326+08	\N
47	26dc5360-397b-4612-b90f-bbfd1bcc23e7	250405-0000047	3	\N	takeout	completed	f	\N	\N	\N	0.00	450.00	2025-04-05 10:31:19.56851+08	\N
48	65274851-2c62-431c-aca3-f285bb5ba15a	250408-0000048	2	\N	dine_in	completed	f	\N	\N	\N	0.00	470.00	2025-04-08 15:18:56.608006+08	\N
49	126a6750-2efc-49cf-b2d3-d5a61d696735	250410-0000049	3	\N	dine_in	completed	f	\N	\N	\N	0.00	300.00	2025-04-10 14:12:13.8242+08	\N
50	a4237acb-6b06-462c-bf72-1d1c60591df2	250413-0000050	2	\N	takeout	completed	f	\N	\N	\N	0.00	130.00	2025-04-13 16:58:13.501717+08	\N
51	a3b9f688-e71f-49e1-ab62-6611fa8912b4	250415-0000051	3	\N	takeout	completed	f	\N	\N	\N	0.00	530.00	2025-04-15 08:56:43.16503+08	\N
52	d38807b6-4abc-4411-9451-0ff1139be22d	250418-0000052	2	\N	dine_in	completed	f	\N	\N	\N	0.00	400.00	2025-04-18 13:41:38.81975+08	\N
53	2f834747-bff2-4f76-8794-438c7191488a	250420-0000053	3	\N	dine_in	completed	f	\N	\N	\N	0.00	490.00	2025-04-20 16:56:31.802974+08	\N
54	43354b38-d52e-420d-84e3-46db06ce0fc2	250422-0000054	2	\N	dine_in	completed	f	\N	\N	\N	0.00	170.00	2025-04-22 08:35:42.575134+08	\N
55	4eec27d8-757b-4393-a379-7624b09f4132	250425-0000055	3	\N	dine_in	completed	f	\N	\N	\N	0.00	480.00	2025-04-25 07:16:27.639559+08	\N
56	5e64d1af-c4bd-42cb-b75c-1d2b05de91c8	250427-0000056	2	\N	takeout	completed	f	\N	\N	\N	0.00	150.00	2025-04-27 11:03:35.630536+08	\N
57	1ddb7e12-7702-4472-9d57-1ad0a3f8b438	250430-0000057	3	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2025-04-30 10:49:26.883463+08	\N
58	b48eb9d1-6251-40a6-ad67-af972831591a	250502-0000058	2	\N	takeout	completed	f	\N	\N	\N	0.00	360.00	2025-05-02 13:56:22.452745+08	\N
59	78ac914b-b261-4251-bd2b-d31a94161d0a	250505-0000059	3	\N	takeout	completed	f	\N	\N	\N	0.00	260.00	2025-05-05 16:10:36.157854+08	\N
60	b6364ef0-3daf-46fe-8cdc-24a6aaf735db	250507-0000060	2	\N	takeout	completed	f	\N	\N	\N	0.00	490.00	2025-05-07 08:19:54.470862+08	\N
61	92477347-ebd4-4fd0-b2c1-76e2f0401bf2	250510-0000061	3	\N	dine_in	completed	f	\N	\N	\N	0.00	230.00	2025-05-10 16:13:56.198036+08	\N
62	3c12a486-52b5-4c39-afea-75e375946d72	250512-0000062	2	\N	takeout	completed	f	\N	\N	\N	0.00	480.00	2025-05-12 11:49:53.297334+08	\N
63	a3e0a48b-c92c-41d1-b265-f34374f4501a	250514-0000063	3	\N	dine_in	completed	f	\N	\N	\N	0.00	250.00	2025-05-14 07:16:00.971531+08	\N
64	04715bec-d8f8-4293-ac98-fcb8d9f81f5b	250517-0000064	2	\N	takeout	completed	f	\N	\N	\N	0.00	240.00	2025-05-17 13:21:07.055499+08	\N
65	476c8fb6-4f1b-4ca5-bcc0-c8ac50babf17	250519-0000065	3	\N	takeout	completed	f	\N	\N	\N	0.00	620.00	2025-05-19 10:58:36.378716+08	\N
66	5e104f5c-19ba-44de-ba4f-9c35efa81c6e	250522-0000066	2	\N	dine_in	completed	f	\N	\N	\N	0.00	150.00	2025-05-22 12:31:41.702223+08	\N
67	22960bfd-7e59-4609-98b7-8ee2f9a8f004	250524-0000067	3	\N	takeout	completed	f	\N	\N	\N	0.00	510.00	2025-05-24 15:54:14.063552+08	\N
68	734fb78c-cd26-47fd-8419-76eac21c6572	250527-0000068	2	\N	takeout	completed	f	\N	\N	\N	0.00	290.00	2025-05-27 14:14:11.786928+08	\N
69	289c3f24-6f2e-4797-8910-9531156a5314	250529-0000069	3	\N	dine_in	completed	f	\N	\N	\N	0.00	340.00	2025-05-29 16:58:09.687916+08	\N
70	72a9c548-a317-486f-ad15-4f93757c0a89	250531-0000070	2	\N	dine_in	completed	f	\N	\N	\N	0.00	720.00	2025-05-31 09:29:00.703296+08	\N
71	27e0cfbf-375d-4b2f-ab85-dffd72336b1e	250603-0000071	3	\N	dine_in	completed	f	\N	\N	\N	0.00	190.00	2025-06-03 19:50:48.722885+08	\N
72	d4eb7e57-0eb3-4072-b02c-5d5b7775ff9b	250605-0000072	2	\N	takeout	completed	f	\N	\N	\N	0.00	260.00	2025-06-05 18:20:19.338365+08	\N
73	b232612f-a239-44c5-b94a-a9362d680815	250608-0000073	3	\N	dine_in	completed	f	\N	\N	\N	0.00	530.00	2025-06-08 11:56:48.9563+08	\N
74	7ff32b38-6763-407f-83e4-9362baadd727	250610-0000074	2	\N	takeout	completed	f	\N	\N	\N	0.00	460.00	2025-06-10 16:21:54.983668+08	\N
75	3f1e6f21-27db-492b-a15a-96c2145afc8a	250613-0000075	3	\N	takeout	completed	f	\N	\N	\N	0.00	350.00	2025-06-13 11:54:21.656114+08	\N
76	2caf7bfc-4a08-40c3-abbf-d494798b85fd	250615-0000076	2	1	dine_in	completed	f	\N	\N	\N	50.00	450.00	2025-06-15 14:11:28.566716+08	\N
77	7233f404-ffc7-4dd7-ac64-01ac61d103d1	250617-0000077	3	\N	dine_in	completed	f	\N	\N	\N	0.00	480.00	2025-06-17 13:57:15.921935+08	\N
78	68c38cd2-1132-46a1-9208-43a364079b20	250620-0000078	2	\N	dine_in	completed	f	\N	\N	\N	0.00	320.00	2025-06-20 09:28:55.232618+08	\N
79	96e3325e-30de-471a-98bf-2d8dc12a77b8	250622-0000079	3	\N	dine_in	completed	f	\N	\N	\N	0.00	360.00	2025-06-22 09:49:50.561681+08	\N
80	d3252525-7372-46c2-b213-bf29b09d4c33	250625-0000080	2	\N	dine_in	completed	f	\N	\N	\N	0.00	600.00	2025-06-25 19:24:18.268748+08	\N
81	901f1721-f07b-4c79-b5f1-9a16184bf56b	250627-0000081	3	\N	dine_in	completed	f	\N	\N	\N	0.00	490.00	2025-06-27 10:18:11.296419+08	\N
82	deb9f9f8-0a3d-42ad-a033-86d8e160f1c1	250630-0000082	2	\N	dine_in	completed	f	\N	\N	\N	0.00	110.00	2025-06-30 18:33:43.936664+08	\N
83	d54e49ed-b9c8-4924-b19e-4adba0d9f396	250702-0000083	3	\N	takeout	completed	f	\N	\N	\N	0.00	120.00	2025-07-02 18:00:53.323754+08	\N
84	a76ed295-3345-4a81-8081-3282986e74fa	250704-0000084	2	\N	takeout	completed	f	\N	\N	\N	0.00	440.00	2025-07-04 09:44:06.330512+08	\N
85	5728a92c-159b-4672-96e4-b02dc19b413e	250707-0000085	3	\N	dine_in	completed	f	\N	\N	\N	0.00	480.00	2025-07-07 15:30:03.445053+08	\N
86	3e833596-54b1-442e-955b-b799067a606d	250709-0000086	2	\N	takeout	completed	f	\N	\N	\N	0.00	310.00	2025-07-09 10:18:25.930785+08	\N
87	aa44a63a-522c-4449-8cbe-7a243226b7a9	250712-0000087	3	\N	takeout	completed	f	\N	\N	\N	0.00	370.00	2025-07-12 18:28:20.073118+08	\N
88	18ca96a9-7213-4bff-a407-9136a8326d2a	250714-0000088	2	\N	takeout	completed	f	\N	\N	\N	0.00	480.00	2025-07-14 15:31:57.419472+08	\N
89	4591b19a-abd6-4a6a-b3cb-df5f69ffccd7	250717-0000089	3	\N	takeout	completed	f	\N	\N	\N	0.00	590.00	2025-07-17 16:48:52.851604+08	\N
90	597ba197-98c9-41fd-a7d1-e4747833b342	250719-0000090	2	\N	takeout	completed	f	\N	\N	\N	0.00	300.00	2025-07-19 19:09:21.931066+08	\N
91	6865ddd4-383f-440b-ae6e-3672fdf886c4	250722-0000091	3	2	dine_in	completed	f	\N	\N	\N	20.00	270.00	2025-07-22 18:18:04.056658+08	\N
92	545e5866-0fd1-4fbc-8d0f-6515f0610d44	250724-0000092	2	\N	takeout	completed	f	\N	\N	\N	0.00	200.00	2025-07-24 19:56:43.299304+08	\N
93	9c760344-c5da-43a0-ba2a-d6f7faad567f	250726-0000093	3	\N	dine_in	completed	f	\N	\N	\N	0.00	280.00	2025-07-26 07:06:12.471849+08	\N
94	e14d3832-4886-49ad-b5c8-23d10cdc0036	250729-0000094	2	\N	dine_in	completed	f	\N	\N	\N	0.00	290.00	2025-07-29 18:40:23.232281+08	\N
95	d294699d-2ba9-42d8-a08a-ccc781caef4b	250731-0000095	3	\N	takeout	completed	f	\N	\N	\N	0.00	120.00	2025-07-31 16:04:24.470407+08	\N
96	0e3ec8f3-c93d-4498-bbf1-dfc230e57545	250803-0000096	2	\N	dine_in	completed	f	\N	\N	\N	0.00	200.00	2025-08-03 07:40:34.273185+08	\N
97	5fcc0db3-325a-4b4c-9fd2-69121962c40d	250805-0000097	3	\N	dine_in	completed	f	\N	\N	\N	0.00	360.00	2025-08-05 07:16:01.591374+08	\N
98	e6808916-e1e2-4079-8e4d-70b07da6e3ac	250808-0000098	2	\N	takeout	completed	f	\N	\N	\N	0.00	240.00	2025-08-08 13:44:07.693857+08	\N
99	d0198335-8818-456a-b0de-e4acf7f7e1b6	250810-0000099	3	\N	dine_in	completed	f	\N	\N	\N	0.00	660.00	2025-08-10 10:38:29.613795+08	\N
100	286b9a65-ab8f-46ed-b6ee-e8038a115493	250812-0000100	2	\N	takeout	completed	f	\N	\N	\N	0.00	420.00	2025-08-12 07:24:22.841699+08	\N
101	f8ef33b5-9c6d-4262-8dfe-a7e941d6299b	250815-0000101	3	\N	takeout	completed	f	\N	\N	\N	0.00	360.00	2025-08-15 14:24:50.092771+08	\N
102	56c17a45-042d-4294-8299-358f27860ce6	250817-0000102	2	\N	dine_in	completed	f	\N	\N	\N	0.00	150.00	2025-08-17 16:03:32.558481+08	\N
103	e7005e73-a88a-4ae0-9788-f7838b3232b3	250820-0000103	3	\N	dine_in	completed	f	\N	\N	\N	0.00	570.00	2025-08-20 17:19:34.550449+08	\N
104	91c455ff-c0a7-44fb-9f26-467c8fce5676	250822-0000104	2	\N	takeout	completed	f	\N	\N	\N	0.00	460.00	2025-08-22 11:03:47.430181+08	\N
105	f0204db4-8673-4433-8578-39510699a89e	250825-0000105	3	\N	takeout	completed	f	\N	\N	\N	0.00	240.00	2025-08-25 07:21:15.722728+08	\N
106	77f27a27-cd5f-43c8-8ce8-2230032ab965	250827-0000106	2	\N	takeout	completed	f	\N	\N	\N	0.00	640.00	2025-08-27 18:47:53.777903+08	\N
107	fa5d46d2-b193-4df0-bc8b-660d8ec7c555	250829-0000107	3	\N	dine_in	completed	f	\N	\N	\N	0.00	140.00	2025-08-29 09:56:44.430251+08	\N
108	0479ecde-3014-4e88-9b6d-78b7b8966fba	250901-0000108	2	\N	dine_in	completed	f	\N	\N	\N	0.00	510.00	2025-09-01 16:00:52.742096+08	\N
109	44af817f-031f-46c7-a7e9-237e9bb0a8a7	250903-0000109	3	\N	takeout	completed	f	\N	\N	\N	0.00	200.00	2025-09-03 16:21:18.174604+08	\N
110	a9f5ca0e-5265-4918-94b1-e8e5b2d76214	250906-0000110	2	\N	takeout	completed	f	\N	\N	\N	0.00	180.00	2025-09-06 19:50:12.579106+08	\N
111	4dc27bce-e913-4d93-8a0e-0190963bdd5c	250908-0000111	3	\N	dine_in	completed	f	\N	\N	\N	0.00	590.00	2025-09-08 15:42:10.498214+08	\N
112	c95b005f-1725-46af-94cc-5e81c9cdd045	250911-0000112	2	\N	takeout	completed	f	\N	\N	\N	0.00	220.00	2025-09-11 19:10:49.760337+08	\N
113	44d218ee-766a-4ae6-9e86-1722ec9da7eb	250913-0000113	3	\N	takeout	completed	f	\N	\N	\N	0.00	480.00	2025-09-13 10:21:36.369405+08	\N
114	f6b70cb6-e8c1-4cc4-bd1f-a563e5d5ec22	250915-0000114	2	\N	dine_in	completed	f	\N	\N	\N	0.00	420.00	2025-09-15 10:50:12.609363+08	\N
115	84b75514-4f20-47cc-88e8-4f729b946450	250918-0000115	3	\N	dine_in	completed	f	\N	\N	\N	0.00	400.00	2025-09-18 17:29:25.430159+08	\N
116	bd05b430-6a7f-4032-b4a4-b42c8c6084d1	250920-0000116	2	\N	dine_in	completed	f	\N	\N	\N	0.00	90.00	2025-09-20 13:50:03.712566+08	\N
117	e1f7c60a-ddf9-4bb2-a6c2-90bbc23bea2e	250923-0000117	3	\N	dine_in	completed	f	\N	\N	\N	0.00	690.00	2025-09-23 11:12:03.656581+08	\N
118	7b94a7cd-2f9b-44ae-bcc0-b70c29fc10cd	250925-0000118	2	\N	dine_in	completed	f	\N	\N	\N	0.00	490.00	2025-09-25 17:48:54.830305+08	\N
119	8d727657-3b43-4005-b15b-fc5f43d37b2a	250928-0000119	3	\N	dine_in	completed	f	\N	\N	\N	0.00	410.00	2025-09-28 10:22:35.27044+08	\N
120	6887bca4-73dd-4125-9dc1-d4f48c4ee33b	250930-0000120	2	\N	takeout	completed	f	\N	\N	\N	0.00	130.00	2025-09-30 17:29:31.484098+08	\N
121	7118196e-ca08-4675-af00-29b36f38a804	251003-0000121	3	\N	dine_in	completed	f	\N	\N	\N	0.00	320.00	2025-10-03 13:29:09.951787+08	\N
122	5b99acc4-8b7c-4824-b6dd-36234e341fdd	251005-0000122	2	\N	dine_in	completed	f	\N	\N	\N	0.00	580.00	2025-10-05 17:32:52.694705+08	\N
123	19d4ac9b-b483-4cb0-9604-ffcbce01a987	251007-0000123	3	\N	dine_in	completed	f	\N	\N	\N	0.00	300.00	2025-10-07 20:15:43.569489+08	\N
124	25d7029e-fa73-4993-b0bf-17997788f5c3	251010-0000124	2	\N	takeout	completed	f	\N	\N	\N	0.00	430.00	2025-10-10 11:35:48.479033+08	\N
125	ba056283-51ff-45d4-ad8a-375b3c88945e	251012-0000125	3	\N	takeout	completed	f	\N	\N	\N	0.00	230.00	2025-10-12 18:34:59.714145+08	\N
126	bddacbd0-9b8c-44ff-8c0d-5ebcd48f76a7	251015-0000126	2	\N	takeout	completed	f	\N	\N	\N	0.00	440.00	2025-10-15 15:03:50.878947+08	\N
127	4e056760-0411-4a80-a71e-6a62d4e03b7f	251017-0000127	3	\N	takeout	completed	f	\N	\N	\N	0.00	470.00	2025-10-17 07:31:34.393823+08	\N
128	024efb6b-092c-422e-82ca-97ff3c341973	251020-0000128	2	\N	dine_in	completed	f	\N	\N	\N	0.00	530.00	2025-10-20 17:09:52.804803+08	\N
129	e3738a80-744c-4327-982f-485d1e5e50ec	251022-0000129	3	\N	dine_in	completed	f	\N	\N	\N	0.00	370.00	2025-10-22 10:23:02.711669+08	\N
130	4d44b19e-5449-4829-beb4-8846bfe34b21	251024-0000130	2	2	dine_in	completed	f	\N	\N	\N	20.00	550.00	2025-10-24 20:59:02.183014+08	\N
131	23ced072-2146-4f7c-b72b-cccb2eb79522	251027-0000131	3	\N	dine_in	completed	f	\N	\N	\N	0.00	280.00	2025-10-27 18:12:43.20636+08	\N
132	f0d58a2c-eed7-4d55-82d8-c5cb4938a9bd	251029-0000132	2	1	dine_in	completed	f	\N	\N	\N	68.00	612.00	2025-10-29 10:25:19.280314+08	\N
133	8fd61c08-c011-492a-b1c6-50783042e431	251101-0000133	3	\N	takeout	completed	f	\N	\N	\N	0.00	210.00	2025-11-01 13:58:21.245561+08	\N
134	42d9e29f-a877-4835-9901-52f0d64bed66	251103-0000134	2	\N	takeout	completed	f	\N	\N	\N	0.00	310.00	2025-11-03 09:27:21.89261+08	\N
135	8c65fc62-34ce-4090-8c57-19f2670596b6	251106-0000135	3	\N	takeout	completed	f	\N	\N	\N	0.00	500.00	2025-11-06 13:10:28.710748+08	\N
136	097bfe0c-51f6-4fd6-83e7-de6eb32b8efd	251108-0000136	2	\N	takeout	completed	f	\N	\N	\N	0.00	490.00	2025-11-08 20:18:50.125772+08	\N
137	1710f3a2-450f-4832-baf8-aaf0fca9efc3	251110-0000137	3	1	dine_in	completed	f	\N	\N	\N	41.00	369.00	2025-11-10 15:44:51.87093+08	\N
138	65a9ec9c-f95f-414c-b49e-f8c01775fa5e	251113-0000138	2	\N	takeout	completed	f	\N	\N	\N	0.00	320.00	2025-11-13 18:07:11.306994+08	\N
139	3671c5de-8f61-4ddc-8515-89347e272410	251115-0000139	3	\N	dine_in	completed	f	\N	\N	\N	0.00	200.00	2025-11-15 10:41:56.468796+08	\N
140	fae6069b-48b2-48f8-8a61-66ad6a65f882	251118-0000140	2	\N	takeout	completed	f	\N	\N	\N	0.00	300.00	2025-11-18 17:17:55.326023+08	\N
141	5eda892e-7bbd-4de6-a46c-991bd5ba24e6	251120-0000141	3	\N	dine_in	completed	f	\N	\N	\N	0.00	320.00	2025-11-20 17:43:07.536594+08	\N
142	75893f7f-8830-4926-87ed-f3fec7a8f811	251123-0000142	2	\N	dine_in	completed	f	\N	\N	\N	0.00	350.00	2025-11-23 09:49:38.499027+08	\N
143	74f2464b-0029-4467-b7fd-5042f5a3f3a7	251125-0000143	3	\N	takeout	completed	f	\N	\N	\N	0.00	520.00	2025-11-25 11:05:02.770312+08	\N
144	4af42839-5c94-48c3-85ba-1ae6ee546fce	251127-0000144	2	\N	takeout	completed	f	\N	\N	\N	0.00	540.00	2025-11-27 10:35:11.723155+08	\N
145	7fbbd68c-59fb-4ae0-8cf0-dadc69e5ba66	251130-0000145	3	\N	dine_in	completed	f	\N	\N	\N	0.00	350.00	2025-11-30 10:44:17.862325+08	\N
146	aa669e0e-a4ed-4044-9ed1-92f1e29eac30	251202-0000146	2	\N	dine_in	completed	f	\N	\N	\N	0.00	450.00	2025-12-02 14:56:17.867178+08	\N
147	fe975743-51aa-4c12-a7dc-f04287316210	251205-0000147	3	\N	dine_in	completed	f	\N	\N	\N	0.00	330.00	2025-12-05 19:27:33.963645+08	\N
148	bc36dd9f-5fe7-4312-8779-e5b13edea0b3	251207-0000148	2	\N	dine_in	completed	f	\N	\N	\N	0.00	230.00	2025-12-07 10:29:19.01142+08	\N
149	b81931fa-d858-4700-ae64-bc9a00358360	251210-0000149	3	\N	dine_in	completed	f	\N	\N	\N	0.00	400.00	2025-12-10 08:59:52.500379+08	\N
150	0f92b59a-ced7-48cb-8dd0-28db1b90a70e	251212-0000150	2	\N	takeout	completed	f	\N	\N	\N	0.00	290.00	2025-12-12 15:22:08.726531+08	\N
151	6da32dfb-0add-44df-8c02-95a6a4def34c	251215-0000151	3	\N	dine_in	completed	f	\N	\N	\N	0.00	390.00	2025-12-15 17:21:15.558328+08	\N
152	ae725a8e-98e5-4e59-8030-5b43f1700f5e	251217-0000152	2	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2025-12-17 11:55:32.626265+08	\N
153	14daa41a-05e9-4886-bc8a-32738097a4e0	251219-0000153	3	\N	takeout	completed	f	\N	\N	\N	0.00	380.00	2025-12-19 17:07:24.109182+08	\N
154	57802f2d-3abf-4098-8168-8e16fef65a79	251222-0000154	2	\N	dine_in	completed	f	\N	\N	\N	0.00	290.00	2025-12-22 14:42:15.091432+08	\N
155	41cca5e9-b33b-4afc-bcff-b21734ccd6f6	251224-0000155	3	\N	dine_in	completed	f	\N	\N	\N	0.00	370.00	2025-12-24 15:23:37.130819+08	\N
156	51f4fd5e-ae93-4029-b6bd-d11358ff4d6a	251227-0000156	2	1	takeout	completed	f	\N	\N	\N	62.00	558.00	2025-12-27 08:41:58.236211+08	\N
157	9bade853-e5a9-4553-a665-fd63bf362e07	251229-0000157	3	\N	dine_in	completed	f	\N	\N	\N	0.00	290.00	2025-12-29 17:01:24.692263+08	\N
158	69add3d4-cbfd-4246-b9e2-20de0875ac1e	260101-0000158	2	\N	dine_in	completed	f	\N	\N	\N	0.00	600.00	2026-01-01 13:32:01.990578+08	\N
159	0d539c76-d64d-42bd-a2b5-9d44c62116f8	260103-0000159	3	\N	takeout	completed	f	\N	\N	\N	0.00	640.00	2026-01-03 13:21:25.880626+08	\N
160	a9d339cc-e54a-4115-bf2a-e668fa29afbc	260105-0000160	2	\N	dine_in	completed	f	\N	\N	\N	0.00	570.00	2026-01-05 14:37:18.538578+08	\N
161	84fa0caa-7495-40b3-97b9-0116c002511c	260108-0000161	3	\N	dine_in	completed	f	\N	\N	\N	0.00	320.00	2026-01-08 13:26:56.94001+08	\N
162	8ccdba62-8b84-4191-8b76-1f97bb824b9d	260110-0000162	2	\N	dine_in	completed	f	\N	\N	\N	0.00	110.00	2026-01-10 16:16:38.057007+08	\N
163	1d86d73c-47ff-4f82-9ea8-2a83363616f0	260113-0000163	3	\N	takeout	completed	f	\N	\N	\N	0.00	460.00	2026-01-13 19:12:29.483486+08	\N
164	2362293e-e8ea-42ca-8c70-290abd21191c	260115-0000164	2	\N	takeout	completed	f	\N	\N	\N	0.00	160.00	2026-01-15 20:58:51.432037+08	\N
165	b5879d0b-0da1-4caa-aadf-25149c75e5e2	260118-0000165	3	\N	takeout	completed	f	\N	\N	\N	0.00	690.00	2026-01-18 08:30:42.856601+08	\N
166	4095cfd8-5119-461f-b31e-859371f61b7c	260120-0000166	2	\N	dine_in	completed	f	\N	\N	\N	0.00	380.00	2026-01-20 16:10:34.028325+08	\N
167	c5b3f0c9-8919-44a4-8d0e-ada257d3d908	260122-0000167	3	\N	dine_in	completed	f	\N	\N	\N	0.00	460.00	2026-01-22 18:39:55.638217+08	\N
168	9f12832b-1809-4ce8-9e05-308fc2914fc1	260125-0000168	2	\N	dine_in	completed	f	\N	\N	\N	0.00	240.00	2026-01-25 14:37:53.392721+08	\N
169	1d2f9307-87df-4a9f-bbbe-52661200d074	260127-0000169	3	\N	takeout	completed	f	\N	\N	\N	0.00	210.00	2026-01-27 13:43:21.017423+08	\N
170	9af44bf1-9f7e-4afb-a3e2-b2d66a7e5dc9	260130-0000170	2	\N	dine_in	completed	f	\N	\N	\N	0.00	530.00	2026-01-30 20:00:45.793481+08	\N
171	420f1134-87b8-414d-9118-6e74e6037499	260201-0000171	3	\N	takeout	completed	f	\N	\N	\N	0.00	370.00	2026-02-01 13:34:25.835705+08	\N
172	88e7bcb5-4469-4eba-a194-2c7327941364	260204-0000172	2	\N	dine_in	completed	f	\N	\N	\N	0.00	410.00	2026-02-04 14:18:01.658447+08	\N
173	10ba77a4-eba9-4af6-94b7-ba2d5a06dad5	260206-0000173	3	\N	dine_in	completed	f	\N	\N	\N	0.00	480.00	2026-02-06 07:22:23.987988+08	\N
174	73ca20f3-ddcc-4a94-a0dc-713228efc477	260208-0000174	2	\N	dine_in	completed	f	\N	\N	\N	0.00	380.00	2026-02-08 12:14:56.841344+08	\N
175	1fccdea0-309d-4cb8-964f-4b7444dbe131	260211-0000175	3	\N	takeout	completed	f	\N	\N	\N	0.00	610.00	2026-02-11 20:39:25.937566+08	\N
176	cfd4e6c7-b7c0-43ad-b855-f2fdcd2925a9	260213-0000176	2	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2026-02-13 09:17:51.421721+08	\N
177	d2c55147-d27f-4db9-b4d9-b8b0c6d626cb	260216-0000177	3	\N	dine_in	completed	f	\N	\N	\N	0.00	240.00	2026-02-16 11:50:39.312105+08	\N
178	bbc7117e-a0b2-4066-bc0b-d4fb069f5063	260218-0000178	2	\N	takeout	completed	f	\N	\N	\N	0.00	460.00	2026-02-18 08:00:12.821303+08	\N
179	60bd969c-e4fc-4027-ab24-a2566c33099f	260221-0000179	3	\N	dine_in	completed	f	\N	\N	\N	0.00	610.00	2026-02-21 20:49:11.97276+08	\N
180	b9540ba8-2764-4ac5-af3f-2cd641e40c0e	260223-0000180	2	\N	dine_in	completed	f	\N	\N	\N	0.00	480.00	2026-02-23 19:18:38.015833+08	\N
181	baaa0d1f-1673-4c02-9333-f5c627be2dc8	260226-0000181	3	\N	takeout	completed	f	\N	\N	\N	0.00	220.00	2026-02-26 18:07:36.283814+08	\N
182	b6fa4bc9-2dbe-4c6d-b671-0a30d0a2b62f	260228-0000182	2	\N	takeout	completed	f	\N	\N	\N	0.00	270.00	2026-02-28 17:51:19.361068+08	\N
183	40bb79db-a843-43f2-ab42-a8c383b728c2	260302-0000183	3	\N	dine_in	completed	f	\N	\N	\N	0.00	360.00	2026-03-02 16:48:25.626136+08	\N
184	e5e2cd52-fbe8-4ec0-a9f5-a0639b70e984	260305-0000184	2	\N	dine_in	completed	f	\N	\N	\N	0.00	610.00	2026-03-05 10:46:47.42479+08	\N
185	1f629d04-7534-409e-8011-b7b99a358038	260307-0000185	3	\N	takeout	completed	f	\N	\N	\N	0.00	410.00	2026-03-07 13:26:57.65252+08	\N
186	f7163c92-5a0a-4cc3-b561-dc7f30a6f6d3	260310-0000186	2	\N	dine_in	completed	f	\N	\N	\N	0.00	490.00	2026-03-10 14:56:59.543312+08	\N
187	cf75ea68-a09f-4164-a441-1b4efb4293bf	260312-0000187	3	\N	takeout	completed	f	\N	\N	\N	0.00	190.00	2026-03-12 18:04:59.63548+08	\N
188	9be0f0a5-5799-489a-9898-0b76bfcc1bd8	260315-0000188	2	\N	takeout	completed	f	\N	\N	\N	0.00	540.00	2026-03-15 08:27:22.992898+08	\N
189	7cb8ce11-3a86-4122-9ec4-343047d949f1	260317-0000189	3	\N	dine_in	completed	f	\N	\N	\N	0.00	130.00	2026-03-17 07:53:30.966227+08	\N
190	42d4cc43-65af-415d-a364-8c7816d7121c	260319-0000190	2	2	dine_in	completed	f	\N	\N	\N	20.00	420.00	2026-03-19 08:07:39.412359+08	\N
191	62c6f1cf-2a8d-446a-946b-023c9c8c73a6	260322-0000191	3	\N	takeout	completed	f	\N	\N	\N	0.00	270.00	2026-03-22 10:51:30.537623+08	\N
192	e6777f0d-dbd2-4767-a3db-4a9e0baac640	260324-0000192	2	\N	dine_in	completed	f	\N	\N	\N	0.00	400.00	2026-03-24 20:32:57.761665+08	\N
193	9a877f43-ce39-4fc2-a63b-280bcb105711	260327-0000193	3	\N	takeout	completed	f	\N	\N	\N	0.00	610.00	2026-03-27 08:58:13.103077+08	\N
194	95957b12-aac8-492e-8406-ffcb95ddcf84	260329-0000194	2	\N	dine_in	completed	f	\N	\N	\N	0.00	580.00	2026-03-29 12:59:41.81959+08	\N
195	6c93b528-63f1-4b04-b799-896ca8b175f5	260401-0000195	3	\N	dine_in	completed	f	\N	\N	\N	0.00	580.00	2026-04-01 09:51:29.836275+08	\N
196	b2bb3e39-edd5-4a6c-a025-ff0cc6c22b53	260403-0000196	2	\N	dine_in	completed	f	\N	\N	\N	0.00	610.00	2026-04-03 14:37:58.621649+08	\N
197	f3cc8c77-c7d5-44b1-99a2-93a89157482f	260405-0000197	3	1	dine_in	completed	f	\N	\N	\N	34.00	306.00	2026-04-05 20:36:43.290399+08	\N
198	3641d4d7-a1a6-4239-8d58-63ca3ca3ce00	260408-0000198	2	\N	dine_in	completed	f	\N	\N	\N	0.00	520.00	2026-04-08 12:30:40.256883+08	\N
199	6ca70a00-03ff-4630-9ee1-cfc4fb7bba61	260410-0000199	3	\N	dine_in	completed	f	\N	\N	\N	0.00	510.00	2026-04-10 17:08:13.934615+08	\N
200	afaf768c-cfb4-489e-a3e9-577d4f5da9d6	260413-0000200	2	\N	takeout	completed	f	\N	\N	\N	0.00	420.00	2026-04-13 08:33:42.151507+08	\N
201	50255295-c3b9-4de2-acec-f21352250ce9	260415-0000201	3	\N	takeout	completed	f	\N	\N	\N	0.00	480.00	2026-04-15 16:42:18.576847+08	\N
202	c67eb0a8-c581-4bbb-8163-afd7415d63b2	260418-0000202	2	\N	takeout	completed	f	\N	\N	\N	0.00	480.00	2026-04-18 11:36:05.563423+08	\N
203	5d7d4dc3-46e6-4426-813e-74beb0e73f42	260420-0000203	3	\N	dine_in	completed	f	\N	\N	\N	0.00	150.00	2026-04-20 17:44:46.886007+08	\N
204	d6410a5f-81bb-429f-9de5-5c2c5c8af17e	260422-0000204	2	\N	dine_in	completed	f	\N	\N	\N	0.00	510.00	2026-04-22 07:33:47.816149+08	\N
205	13c6b9bf-bea4-4e33-aeb6-e56e0347eade	260425-0000205	3	\N	dine_in	completed	f	\N	\N	\N	0.00	530.00	2026-04-25 08:06:33.472573+08	\N
206	257847b1-b534-41a7-97fc-afc06a65bc68	260427-0000206	2	\N	dine_in	completed	f	\N	\N	\N	0.00	360.00	2026-04-27 11:00:53.678346+08	\N
207	c2409b8a-af15-47e0-89da-8e61ca378ad9	260430-0000207	3	\N	takeout	completed	f	\N	\N	\N	0.00	400.00	2026-04-30 16:35:12.036304+08	\N
208	a3ab7c53-b79d-45b1-8dfa-6656b3a254c1	260502-0000208	2	\N	takeout	completed	f	\N	\N	\N	0.00	400.00	2026-05-02 17:59:22.675973+08	\N
209	c3ec62ef-13cd-4bea-9b2c-15ac0bc44b6a	260505-0000209	3	\N	dine_in	completed	f	\N	\N	\N	0.00	410.00	2026-05-05 08:04:47.413411+08	\N
210	11de2ca8-7427-42d8-baa8-caf2619d349c	260507-0000210	2	\N	dine_in	completed	f	\N	\N	\N	0.00	500.00	2026-05-07 17:23:12.282405+08	\N
211	05a74648-0818-4b8c-ba57-f9c3da912efe	260510-0000211	3	\N	takeout	completed	f	\N	\N	\N	0.00	400.00	2026-05-10 15:43:50.603485+08	\N
212	a6a9ac49-13e3-46bd-a8fa-04cc558598f1	260512-0000212	2	1	dine_in	completed	f	\N	\N	\N	28.00	252.00	2026-05-12 16:11:27.188111+08	\N
213	eac50b20-67ad-4ff2-a005-8662dcb36a45	260514-0000213	3	\N	takeout	completed	f	\N	\N	\N	0.00	300.00	2026-05-14 09:18:27.972062+08	\N
214	f48cd81a-d3ac-4c60-bef2-ea1c48ae2e67	260517-0000214	2	2	dine_in	completed	f	\N	\N	\N	20.00	220.00	2026-05-17 19:58:31.545275+08	\N
215	be60de49-71fe-4ccc-a98a-8f6c598d61d4	260519-0000215	3	\N	takeout	completed	f	\N	\N	\N	0.00	500.00	2026-05-19 18:11:20.762802+08	\N
216	89bbd73e-ab08-41f2-bfb9-fdbeb10fb306	260522-0000216	2	\N	takeout	completed	f	\N	\N	\N	0.00	170.00	2026-05-22 13:27:29.604841+08	\N
217	e77739d3-13d9-4be8-b864-f129fccf413b	260524-0000217	3	\N	takeout	completed	f	\N	\N	\N	0.00	390.00	2026-05-24 19:16:45.011663+08	\N
218	91470e7c-4424-4ccb-a520-3d0aae8c63d2	260527-0000218	2	\N	takeout	completed	f	\N	\N	\N	0.00	490.00	2026-05-27 15:35:51.134998+08	\N
219	c1fb21d9-bef5-40b9-9c37-7c79594b99a1	260529-0000219	3	\N	dine_in	completed	f	\N	\N	\N	0.00	240.00	2026-05-29 16:20:57.516815+08	\N
220	4202f0e7-c275-4303-94a8-d913156c3437	260531-0000220	2	\N	dine_in	completed	f	\N	\N	\N	0.00	130.00	2026-05-31 18:58:17.102198+08	\N
221	af499fcd-8729-45ff-938b-c1f4ff25ff59	260603-0000221	3	\N	dine_in	completed	f	\N	\N	\N	0.00	210.00	2026-06-03 12:23:24.842667+08	\N
222	02701a00-39a3-47eb-9ed9-002a9c8de728	260605-0000222	2	\N	takeout	completed	f	\N	\N	\N	0.00	220.00	2026-06-05 19:01:36.898701+08	\N
223	4cbcc2aa-5734-4a0d-97b5-78870a764ea5	260608-0000223	3	\N	dine_in	completed	f	\N	\N	\N	0.00	460.00	2026-06-08 15:32:08.887897+08	\N
224	835cfb2d-be61-42ac-8200-64964020208b	260610-0000224	2	\N	dine_in	completed	f	\N	\N	\N	0.00	390.00	2026-06-10 19:31:27.153011+08	\N
225	e756e80b-e0c7-4904-9616-049fe2c6fa29	260613-0000225	3	\N	dine_in	completed	f	\N	\N	\N	0.00	250.00	2026-06-13 20:32:03.355892+08	\N
226	159e2cf4-6bc9-4ddf-ab42-d6b585799174	260615-0000226	2	\N	dine_in	completed	f	\N	\N	\N	0.00	270.00	2026-06-15 20:53:42.658016+08	\N
227	4f22c9f4-5146-4aea-8d18-c24174c56221	260617-0000227	3	\N	dine_in	completed	f	\N	\N	\N	0.00	420.00	2026-06-17 07:13:26.954741+08	\N
228	68455141-e2a3-485b-9ea3-c0fbbd7bf639	260620-0000228	2	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2026-06-20 18:49:27.351008+08	\N
229	dc3226f8-f16e-4726-a0fe-e56c2f170a54	260622-0000229	3	\N	dine_in	completed	f	\N	\N	\N	0.00	130.00	2026-06-22 19:48:58.540641+08	\N
230	53dec35b-232b-4dad-92c3-e90c1e1896ed	260625-0000230	2	\N	dine_in	completed	f	\N	\N	\N	0.00	390.00	2026-06-25 18:58:57.894897+08	\N
231	f9ae674f-1efc-4627-b1b8-ad7cc1fc6fa1	260627-0000231	3	\N	dine_in	completed	f	\N	\N	\N	0.00	390.00	2026-06-27 14:54:05.370962+08	\N
232	a175a3b5-792e-4d07-8cb0-821b299770b1	260630-0000232	2	\N	takeout	completed	f	\N	\N	\N	0.00	240.00	2026-06-30 10:11:01.537286+08	\N
233	1b417cec-a860-4000-872f-0c8fbe75ee3a	260702-0000233	3	\N	dine_in	completed	f	\N	\N	\N	0.00	300.00	2026-07-02 16:49:26.253447+08	\N
234	b6b8e6b1-054d-4d8e-84a1-528507a5dc01	260704-0000234	2	\N	takeout	completed	f	\N	\N	\N	0.00	130.00	2026-07-04 19:17:37.469192+08	\N
235	03a14002-831c-448e-97d5-dae33d565109	260707-0000235	3	\N	takeout	completed	f	\N	\N	\N	0.00	380.00	2026-07-07 11:02:47.906047+08	\N
236	75793987-393d-4f56-9ec1-ed988534e2af	260709-0000236	2	1	takeout	completed	f	\N	\N	\N	10.00	90.00	2026-07-09 17:15:34.773995+08	\N
237	905085b4-6e3c-415a-b3e8-e5b30ef38c95	260712-0000237	3	\N	dine_in	completed	f	\N	\N	\N	0.00	470.00	2026-07-12 13:46:00.080145+08	\N
238	78a0988e-3719-4fa3-84ba-f6a84d15b417	260714-0000238	2	\N	takeout	completed	f	\N	\N	\N	0.00	140.00	2026-07-14 17:28:57.513165+08	\N
239	31a042d7-a76c-443d-86bd-d9231452fbc0	260717-0000239	3	\N	dine_in	completed	f	\N	\N	\N	0.00	530.00	2026-07-17 14:58:42.35656+08	\N
240	8ecc080d-7d44-4456-a79d-396db5b554be	260719-0000240	2	\N	takeout	completed	f	\N	\N	\N	0.00	400.00	2026-07-19 09:30:48.092106+08	\N
241	5e3e5c2f-08cf-4a39-abfd-fea8e201c4c8	260722-0000241	3	\N	dine_in	completed	f	\N	\N	\N	0.00	700.00	2026-07-22 09:58:39.295607+08	\N
242	a32488ad-aca8-4c38-9a4c-9e637c765f9d	260724-0000242	2	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2026-07-24 20:29:10.136001+08	\N
243	d8feec63-cec3-47c1-829c-8e6e83555e82	260726-0000243	3	\N	takeout	completed	f	\N	\N	\N	0.00	520.00	2026-07-26 07:48:06.705621+08	\N
244	2f9f6b22-e651-48ff-bb89-aad723a827b1	260729-0000244	2	\N	takeout	completed	f	\N	\N	\N	0.00	460.00	2026-07-29 14:15:38.916091+08	\N
245	74725324-e8f2-400b-adbc-d53e8320a1a6	260731-0000245	3	\N	dine_in	completed	f	\N	\N	\N	0.00	440.00	2026-07-31 16:37:19.093127+08	\N
246	d493a667-5cbc-4862-a269-5880fe6dab2d	260803-0000246	2	\N	dine_in	completed	f	\N	\N	\N	0.00	280.00	2026-08-03 11:42:56.0931+08	\N
247	31a1c52e-9963-4c38-b5df-2c9212f5e033	260805-0000247	3	\N	dine_in	completed	f	\N	\N	\N	0.00	430.00	2026-08-05 10:53:11.478228+08	\N
248	78ab8223-64b7-4e15-ada2-195aa8160835	260808-0000248	2	\N	takeout	completed	f	\N	\N	\N	0.00	260.00	2026-08-08 15:26:31.041759+08	\N
249	412a8ea1-ca55-4bf4-bc17-c201f1058a67	260810-0000249	3	\N	dine_in	completed	f	\N	\N	\N	0.00	450.00	2026-08-10 17:57:07.917898+08	\N
250	f034624d-c58c-4849-804a-1ddbcd5d1043	260812-0000250	2	\N	takeout	completed	f	\N	\N	\N	0.00	310.00	2026-08-12 10:46:54.497245+08	\N
251	09ec12b7-0b77-40d6-8e4c-b69b18b7ccb6	260815-0000251	3	\N	dine_in	completed	f	\N	\N	\N	0.00	240.00	2026-08-15 08:03:14.056273+08	\N
252	7ea72939-31fe-4b97-9756-ec1f17ad7c22	260817-0000252	2	\N	takeout	completed	f	\N	\N	\N	0.00	540.00	2026-08-17 14:39:34.115692+08	\N
253	266ddf6b-293d-4817-9b6e-8476a04d1a24	260820-0000253	3	\N	takeout	completed	f	\N	\N	\N	0.00	340.00	2026-08-20 14:54:00.812204+08	\N
254	06aa343e-13f0-4d7f-b5d5-e9a76c377474	260822-0000254	2	2	dine_in	completed	f	\N	\N	\N	20.00	210.00	2026-08-22 14:23:00.04648+08	\N
255	f9868391-df3d-460f-98aa-96f2e62266da	260825-0000255	3	\N	dine_in	completed	f	\N	\N	\N	0.00	230.00	2026-08-25 17:24:55.727782+08	\N
256	318f51c9-a9f5-4f62-aad8-43b02992078f	260827-0000256	2	\N	dine_in	completed	f	\N	\N	\N	0.00	630.00	2026-08-27 19:04:06.578712+08	\N
257	97410cea-22ef-488b-b806-0630d1c60aa5	260829-0000257	3	\N	takeout	completed	f	\N	\N	\N	0.00	370.00	2026-08-29 08:04:58.679765+08	\N
258	5bee93a4-b34e-4819-99b3-56296fe1e61d	260901-0000258	2	\N	dine_in	completed	f	\N	\N	\N	0.00	100.00	2026-09-01 20:50:48.157316+08	\N
259	f321d2e8-1e45-479a-956c-1916559c78eb	260903-0000259	3	\N	takeout	completed	f	\N	\N	\N	0.00	140.00	2026-09-03 13:27:56.487874+08	\N
260	e294dc3e-1599-4017-9261-753f1c474cc6	260906-0000260	2	\N	takeout	completed	f	\N	\N	\N	0.00	400.00	2026-09-06 12:18:34.181226+08	\N
261	6c04ab31-c1fa-43fe-99f9-115cd3453ed7	260908-0000261	3	\N	takeout	voided	f	3	Wrong item entered	2026-09-08 18:40:45.104882+08	0.00	690.00	2026-09-08 18:35:45.104882+08	\N
262	f9d39e3d-977d-4d03-9ab7-4e3cd3c0e635	260911-0000262	2	\N	takeout	completed	f	\N	\N	\N	0.00	330.00	2026-09-11 08:11:18.17393+08	\N
263	97ee379b-2098-4fd3-9235-7a80c2b3ea0b	260913-0000263	3	\N	dine_in	completed	f	\N	\N	\N	0.00	490.00	2026-09-13 18:35:22.544034+08	\N
264	936f5507-a567-435d-b3df-e0f3b86a9f45	260915-0000264	2	\N	takeout	voided	f	2	Customer changed mind	2026-09-15 12:09:02.837709+08	0.00	370.00	2026-09-15 12:04:02.837709+08	\N
265	3678e6be-e20b-4d95-9b5d-5f520e7eca73	260918-0000265	3	\N	takeout	completed	f	\N	\N	\N	0.00	510.00	2026-09-18 10:16:03.556119+08	\N
266	f09765b5-dc66-417c-b0b0-4d4df6e291ba	260920-0000266	2	\N	dine_in	completed	f	\N	\N	\N	0.00	220.00	2026-09-20 20:04:51.660758+08	\N
267	5fdd4aa4-d4d8-48ff-a529-8d2b157d9b62	260923-0000267	3	\N	takeout	completed	f	\N	\N	\N	0.00	440.00	2026-09-23 11:12:57.891462+08	\N
268	b7fde567-dd6a-45a0-8e61-2a5676fdf6e3	260925-0000268	2	\N	dine_in	completed	f	\N	\N	\N	0.00	340.00	2026-09-25 19:23:40.700244+08	\N
269	587d0030-15f3-449a-a082-9ab044b76a08	260928-0000269	3	\N	takeout	completed	f	\N	\N	\N	0.00	430.00	2026-09-28 17:38:16.721896+08	\N
270	ee44babb-ae42-4ec3-874f-9d5c40301df3	260930-0000270	2	\N	dine_in	completed	f	\N	\N	\N	0.00	400.00	2026-09-30 13:30:53.899131+08	\N
271	8e4c5a27-1edd-4657-be16-a07039e22915	261003-0000271	3	\N	dine_in	completed	f	\N	\N	\N	0.00	400.00	2026-10-03 09:13:16.280388+08	\N
272	a502cb0a-92d5-4ff4-a9c3-e8967c9c074c	261005-0000272	2	\N	dine_in	completed	f	\N	\N	\N	0.00	320.00	2026-10-05 18:52:25.959065+08	\N
273	7d94cbaf-5075-4626-a08f-a2b3175eb779	261007-0000273	3	\N	dine_in	completed	f	\N	\N	\N	0.00	580.00	2026-10-07 09:03:21.750159+08	\N
274	36efb06e-1f19-44bf-82b7-3bdab066c568	261010-0000274	2	\N	dine_in	completed	f	\N	\N	\N	0.00	310.00	2026-10-10 14:34:08.646699+08	\N
275	835c29f3-92ec-43e6-9bbd-0eeb1cc716b9	261012-0000275	3	\N	dine_in	completed	f	\N	\N	\N	0.00	230.00	2026-10-12 07:56:37.096774+08	\N
276	a2827b83-095e-41b2-aa17-2d29faabdf36	261015-0000276	2	\N	dine_in	completed	f	\N	\N	\N	0.00	120.00	2026-10-15 09:59:48.022518+08	\N
277	002c795c-342c-4b6d-8593-6793ac3c7332	261017-0000277	3	\N	takeout	completed	f	\N	\N	\N	0.00	420.00	2026-10-17 12:06:36.417736+08	\N
278	89fd2784-ac60-4e1e-aede-02711f73524c	261020-0000278	2	\N	dine_in	completed	f	\N	\N	\N	0.00	570.00	2026-10-20 16:27:27.969267+08	\N
279	e2a77c5c-f702-441e-93f9-5be62239ceca	261022-0000279	3	\N	takeout	voided	f	3	Customer left	2026-10-22 14:09:22.589587+08	0.00	350.00	2026-10-22 14:04:22.589587+08	\N
280	591cba44-6168-436f-9637-92bfc6cca493	261024-0000280	2	\N	dine_in	completed	f	\N	\N	\N	0.00	250.00	2026-10-24 15:31:44.233911+08	\N
281	3674f25d-263f-418d-b99b-aa224f454a43	261027-0000281	3	\N	dine_in	completed	f	\N	\N	\N	0.00	260.00	2026-10-27 10:10:26.741219+08	\N
282	0ed6f203-0df5-4704-be0a-074e0f01d5eb	261029-0000282	2	\N	dine_in	completed	f	\N	\N	\N	0.00	250.00	2026-10-29 07:42:49.1045+08	\N
283	11965ac4-693c-442e-a705-2d9450f9ac7c	261101-0000283	3	\N	takeout	completed	f	\N	\N	\N	0.00	720.00	2026-11-01 14:52:31.767484+08	\N
284	e0680808-21be-4901-96f2-ccb5defb9163	261103-0000284	2	\N	dine_in	completed	f	\N	\N	\N	0.00	690.00	2026-11-03 16:14:50.034802+08	\N
285	0d46d5cf-8cd1-4328-9a80-17b8bf6eeba6	261106-0000285	3	\N	dine_in	completed	f	\N	\N	\N	0.00	420.00	2026-11-06 10:48:51.920336+08	\N
286	bb327fcc-f4e2-42f3-b89e-1951e173e8b0	261108-0000286	2	\N	dine_in	completed	f	\N	\N	\N	0.00	240.00	2026-11-08 07:45:11.971828+08	\N
287	36536ca1-bfec-40aa-b5e5-419937b4c2ed	261110-0000287	3	\N	dine_in	completed	f	\N	\N	\N	0.00	580.00	2026-11-10 20:59:05.452919+08	\N
288	4fad517a-8a59-4304-8b9e-bb5b8859ad3a	261113-0000288	2	\N	dine_in	completed	f	\N	\N	\N	0.00	350.00	2026-11-13 20:02:03.43013+08	\N
289	e41f5c53-9d5c-4be8-8062-adcf6e7d0e8b	261115-0000289	3	\N	takeout	completed	f	\N	\N	\N	0.00	370.00	2026-11-15 10:32:17.62258+08	\N
290	9faf5067-2704-4280-b395-96cccee29570	261118-0000290	2	\N	dine_in	completed	f	\N	\N	\N	0.00	300.00	2026-11-18 19:18:16.598523+08	\N
291	dadc1a21-8cca-4fc0-9b82-aebd9901d449	261120-0000291	3	\N	takeout	completed	f	\N	\N	\N	0.00	710.00	2026-11-20 09:03:04.688823+08	\N
292	5e379357-2949-4543-bb49-ef357f790e2e	261123-0000292	2	\N	takeout	completed	f	\N	\N	\N	0.00	370.00	2026-11-23 08:22:46.862779+08	\N
293	ef1bbb97-80c4-4aa4-be70-6067f1ca49a5	261125-0000293	3	\N	takeout	completed	f	\N	\N	\N	0.00	420.00	2026-11-25 12:26:10.679083+08	\N
294	00d1c75f-a619-47e7-b1c6-892f73bdaf9a	261127-0000294	2	\N	takeout	voided	f	2	Duplicate order	2026-11-27 15:47:44.08578+08	0.00	100.00	2026-11-27 15:42:44.08578+08	\N
295	5534860b-ca0e-4a6b-a9f1-4850edccbbfc	261130-0000295	3	\N	dine_in	completed	f	\N	\N	\N	0.00	250.00	2026-11-30 13:07:28.091776+08	\N
296	46671e71-3ab2-427e-a1b2-c0807b606629	261202-0000296	2	\N	dine_in	completed	f	\N	\N	\N	0.00	520.00	2026-12-02 10:24:26.524182+08	\N
297	8562953b-4812-4a4d-aa5e-0178fde6fd3b	261205-0000297	3	\N	dine_in	completed	f	\N	\N	\N	0.00	340.00	2026-12-05 07:00:14.663951+08	\N
298	54392bc4-d9f4-4b81-b971-8a3bb602686f	261207-0000298	2	\N	dine_in	completed	f	\N	\N	\N	0.00	420.00	2026-12-07 19:42:51.976473+08	\N
301	a2eb6ffe-06c8-4e1c-a00a-b5e973154c8e	261215-0000301	2	\N	dine_in	pending	f	\N	\N	\N	0.00	90.00	2026-12-15 12:38:35.165108+08	\N
299	29a28114-963a-4577-a35c-dda6275fac56	261210-0000299	3	\N	dine_in	completed	f	\N	\N	\N	0.00	1035.00	2026-12-10 19:33:44.121392+08	\N
300	bbf537ec-c141-4728-8775-d86c5c0fa057	261212-0000300	2	\N	dine_in	completed	f	\N	\N	\N	0.00	450.00	2026-12-12 12:48:22.957322+08	\N
334	206dcbdc-4d5f-48df-8c2f-c263248a619f	261215-0000334	2	\N	dine_in	pending	f	\N	\N	\N	0.00	130.00	2026-12-15 12:55:15.309289+08	\N
\.


--
-- TOC entry 5377 (class 0 OID 17301)
-- Dependencies: 242
-- Data for Name: payments; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.payments (payment_id, order_id, method, amount_paid, change_given, status, provider_ref, paid_at) FROM stdin;
1	299	card	1035.00	0.00	paid	REF000000299	2026-12-10 19:35:44.121392+08
2	300	cash	450.00	0.00	paid	\N	2026-12-12 12:50:22.957322+08
3	301	cash	90.00	0.00	paid	\N	2026-12-15 12:38:35.165108+08
36	334	cash	130.00	0.00	paid	\N	2026-12-15 12:55:15.309289+08
\.


--
-- TOC entry 5365 (class 0 OID 17132)
-- Dependencies: 230
-- Data for Name: recipes; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.recipes (item_id, ingredient_id, qty_used) FROM stdin;
1	1	18.000
2	1	18.000
3	2	200.000
3	1	18.000
4	2	150.000
4	1	18.000
5	4	20.000
5	2	180.000
5	1	18.000
6	5	20.000
6	2	180.000
6	1	18.000
7	6	8.000
7	2	200.000
8	7	30.000
8	2	220.000
9	8	120.000
9	4	20.000
10	9	1.000
11	10	1.000
12	11	1.000
13	13	2.000
13	12	120.000
14	15	60.000
14	14	150.000
15	17	200.000
15	16	120.000
\.


--
-- TOC entry 5358 (class 0 OID 17064)
-- Dependencies: 223
-- Data for Name: users; Type: TABLE DATA; Schema: public; Owner: postgres
--

COPY public.users (user_id, full_name, username, password_hash, role, is_active) FROM stdin;
1	Maria Santos	owner1	$2a$06$qsvREU1xlMfJPR9LqIFZ4eTemQ.FWo9NjU462B2I1fUcQYUBTulom	owner	t
2	Carla Reyes	cashier1	$2a$06$ATy9tcfJYxDYmPrk5RMgcOf49BLs6rigTkeG9aXcuB091mizTffQO	cashier	t
3	Dan Cruz	cashier2	$2a$06$W6gKcFtclSdT7ZRBqLAhyuoLHj1be2d32UNW0UcxkUGDAwjib0BmC	cashier	t
4	Ken Dizon	kitchen1	$2a$06$WI0t6BSoGIRt1ft5wbpDNeFXdN0nFxy1bGLOkc/kb1LGWWCLUlhhm	kitchen	t
\.


--
-- TOC entry 5518 (class 0 OID 0)
-- Dependencies: 231
-- Name: addons_addon_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.addons_addon_id_seq', 9, true);


--
-- TOC entry 5519 (class 0 OID 0)
-- Dependencies: 249
-- Name: audit_logs_audit_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.audit_logs_audit_id_seq', 34, true);


--
-- TOC entry 5520 (class 0 OID 0)
-- Dependencies: 247
-- Name: cash_reports_report_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.cash_reports_report_id_seq', 14, true);


--
-- TOC entry 5521 (class 0 OID 0)
-- Dependencies: 224
-- Name: categories_category_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.categories_category_id_seq', 4, true);


--
-- TOC entry 5522 (class 0 OID 0)
-- Dependencies: 233
-- Name: discounts_discount_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.discounts_discount_id_seq', 2, true);


--
-- TOC entry 5523 (class 0 OID 0)
-- Dependencies: 245
-- Name: expenses_expense_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.expenses_expense_id_seq', 120, true);


--
-- TOC entry 5524 (class 0 OID 0)
-- Dependencies: 228
-- Name: ingredients_ingredient_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.ingredients_ingredient_id_seq', 17, true);


--
-- TOC entry 5525 (class 0 OID 0)
-- Dependencies: 243
-- Name: inventory_logs_log_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.inventory_logs_log_id_seq', 3035, true);


--
-- TOC entry 5526 (class 0 OID 0)
-- Dependencies: 226
-- Name: menu_items_item_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.menu_items_item_id_seq', 15, true);


--
-- TOC entry 5527 (class 0 OID 0)
-- Dependencies: 239
-- Name: order_item_addons_order_item_addon_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.order_item_addons_order_item_addon_id_seq', 4, true);


--
-- TOC entry 5528 (class 0 OID 0)
-- Dependencies: 237
-- Name: order_items_order_item_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.order_items_order_item_id_seq', 932, true);


--
-- TOC entry 5529 (class 0 OID 0)
-- Dependencies: 235
-- Name: orders_order_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.orders_order_id_seq', 334, true);


--
-- TOC entry 5530 (class 0 OID 0)
-- Dependencies: 241
-- Name: payments_payment_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.payments_payment_id_seq', 36, true);


--
-- TOC entry 5531 (class 0 OID 0)
-- Dependencies: 222
-- Name: users_user_id_seq; Type: SEQUENCE SET; Schema: public; Owner: postgres
--

SELECT pg_catalog.setval('public.users_user_id_seq', 4, true);


--
-- TOC entry 5125 (class 2606 OID 17169)
-- Name: addons addons_category_id_addon_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.addons
    ADD CONSTRAINT addons_category_id_addon_name_key UNIQUE (category_id, addon_name);


--
-- TOC entry 5127 (class 2606 OID 17167)
-- Name: addons addons_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.addons
    ADD CONSTRAINT addons_pkey PRIMARY KEY (addon_id);


--
-- TOC entry 5168 (class 2606 OID 17418)
-- Name: audit_logs audit_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_pkey PRIMARY KEY (audit_id);


--
-- TOC entry 5163 (class 2606 OID 17394)
-- Name: cash_reports cash_reports_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.cash_reports
    ADD CONSTRAINT cash_reports_pkey PRIMARY KEY (report_id);


--
-- TOC entry 5165 (class 2606 OID 17396)
-- Name: cash_reports cash_reports_user_id_report_date_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.cash_reports
    ADD CONSTRAINT cash_reports_user_id_report_date_key UNIQUE (user_id, report_date);


--
-- TOC entry 5111 (class 2606 OID 17092)
-- Name: categories categories_category_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_category_name_key UNIQUE (category_name);


--
-- TOC entry 5113 (class 2606 OID 17090)
-- Name: categories categories_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_pkey PRIMARY KEY (category_id);


--
-- TOC entry 5129 (class 2606 OID 17196)
-- Name: discounts discounts_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.discounts
    ADD CONSTRAINT discounts_pkey PRIMARY KEY (discount_id);


--
-- TOC entry 5160 (class 2606 OID 17373)
-- Name: expenses expenses_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.expenses
    ADD CONSTRAINT expenses_pkey PRIMARY KEY (expense_id);


--
-- TOC entry 5118 (class 2606 OID 17131)
-- Name: ingredients ingredients_ingredient_name_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ingredients
    ADD CONSTRAINT ingredients_ingredient_name_key UNIQUE (ingredient_name);


--
-- TOC entry 5120 (class 2606 OID 17129)
-- Name: ingredients ingredients_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.ingredients
    ADD CONSTRAINT ingredients_pkey PRIMARY KEY (ingredient_id);


--
-- TOC entry 5158 (class 2606 OID 17344)
-- Name: inventory_logs inventory_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.inventory_logs
    ADD CONSTRAINT inventory_logs_pkey PRIMARY KEY (log_id);


--
-- TOC entry 5116 (class 2606 OID 17106)
-- Name: menu_items menu_items_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.menu_items
    ADD CONSTRAINT menu_items_pkey PRIMARY KEY (item_id);


--
-- TOC entry 5148 (class 2606 OID 17289)
-- Name: order_item_addons order_item_addons_order_item_id_addon_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_item_addons
    ADD CONSTRAINT order_item_addons_order_item_id_addon_id_key UNIQUE (order_item_id, addon_id);


--
-- TOC entry 5150 (class 2606 OID 17287)
-- Name: order_item_addons order_item_addons_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_item_addons
    ADD CONSTRAINT order_item_addons_pkey PRIMARY KEY (order_item_addon_id);


--
-- TOC entry 5145 (class 2606 OID 17263)
-- Name: order_items order_items_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_items
    ADD CONSTRAINT order_items_pkey PRIMARY KEY (order_item_id);


--
-- TOC entry 5137 (class 2606 OID 17231)
-- Name: orders orders_client_uuid_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_client_uuid_key UNIQUE (client_uuid);


--
-- TOC entry 5139 (class 2606 OID 17233)
-- Name: orders orders_order_no_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_order_no_key UNIQUE (order_no);


--
-- TOC entry 5141 (class 2606 OID 17229)
-- Name: orders orders_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_pkey PRIMARY KEY (order_id);


--
-- TOC entry 5152 (class 2606 OID 17322)
-- Name: payments payments_order_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_order_id_key UNIQUE (order_id);


--
-- TOC entry 5154 (class 2606 OID 17320)
-- Name: payments payments_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (payment_id);


--
-- TOC entry 5123 (class 2606 OID 17140)
-- Name: recipes recipes_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.recipes
    ADD CONSTRAINT recipes_pkey PRIMARY KEY (item_id, ingredient_id);


--
-- TOC entry 5107 (class 2606 OID 17079)
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (user_id);


--
-- TOC entry 5109 (class 2606 OID 17081)
-- Name: users users_username_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_username_key UNIQUE (username);


--
-- TOC entry 5169 (class 1259 OID 17435)
-- Name: idx_audit_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_audit_date ON public.audit_logs USING btree (changed_at);


--
-- TOC entry 5170 (class 1259 OID 17434)
-- Name: idx_audit_record; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_audit_record ON public.audit_logs USING btree (table_name, record_id);


--
-- TOC entry 5166 (class 1259 OID 17433)
-- Name: idx_cash_reports_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_cash_reports_date ON public.cash_reports USING btree (report_date);


--
-- TOC entry 5161 (class 1259 OID 17432)
-- Name: idx_expenses_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_expenses_date ON public.expenses USING btree (expense_date);


--
-- TOC entry 5155 (class 1259 OID 17430)
-- Name: idx_invlog_ingredient; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_invlog_ingredient ON public.inventory_logs USING btree (ingredient_id, created_at DESC);


--
-- TOC entry 5156 (class 1259 OID 17431)
-- Name: idx_invlog_order; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_invlog_order ON public.inventory_logs USING btree (order_id) WHERE (order_id IS NOT NULL);


--
-- TOC entry 5114 (class 1259 OID 17428)
-- Name: idx_menu_category; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_menu_category ON public.menu_items USING btree (category_id);


--
-- TOC entry 5146 (class 1259 OID 17427)
-- Name: idx_oia_addon; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_oia_addon ON public.order_item_addons USING btree (addon_id);


--
-- TOC entry 5142 (class 1259 OID 17426)
-- Name: idx_order_items_item; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_order_items_item ON public.order_items USING btree (item_id);


--
-- TOC entry 5143 (class 1259 OID 17425)
-- Name: idx_order_items_order; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_order_items_order ON public.order_items USING btree (order_id) INCLUDE (item_id, quantity, line_total);


--
-- TOC entry 5130 (class 1259 OID 17420)
-- Name: idx_orders_active_queue; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_orders_active_queue ON public.orders USING btree (created_at) WHERE ((status)::text = ANY ((ARRAY['pending'::character varying, 'preparing'::character varying, 'ready'::character varying])::text[]));


--
-- TOC entry 5131 (class 1259 OID 17424)
-- Name: idx_orders_discount; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_orders_discount ON public.orders USING btree (discount_id) WHERE (discount_id IS NOT NULL);


--
-- TOC entry 5132 (class 1259 OID 17423)
-- Name: idx_orders_no_prefix; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_orders_no_prefix ON public.orders USING btree (order_no varchar_pattern_ops);


--
-- TOC entry 5133 (class 1259 OID 17419)
-- Name: idx_orders_sales_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_orders_sales_date ON public.orders USING btree (created_at) INCLUDE (total_amount) WHERE ((status)::text <> 'voided'::text);


--
-- TOC entry 5134 (class 1259 OID 17422)
-- Name: idx_orders_user_date; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_orders_user_date ON public.orders USING btree (user_id, created_at);


--
-- TOC entry 5135 (class 1259 OID 17421)
-- Name: idx_orders_voided; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_orders_voided ON public.orders USING btree (created_at) WHERE ((status)::text = 'voided'::text);


--
-- TOC entry 5121 (class 1259 OID 17429)
-- Name: idx_recipes_ingredient; Type: INDEX; Schema: public; Owner: postgres
--

CREATE INDEX idx_recipes_ingredient ON public.recipes USING btree (ingredient_id);


--
-- TOC entry 5205 (class 2620 OID 17455)
-- Name: order_item_addons trg_addon_recalc; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_addon_recalc AFTER INSERT OR DELETE OR UPDATE ON public.order_item_addons FOR EACH ROW EXECUTE FUNCTION public.fn_trg_addon_recalc();


--
-- TOC entry 5195 (class 2620 OID 17444)
-- Name: addons trg_audit_addons; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_addons AFTER INSERT OR DELETE OR UPDATE ON public.addons FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('addon_id');


--
-- TOC entry 5209 (class 2620 OID 17448)
-- Name: cash_reports trg_audit_cash; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_cash AFTER INSERT OR DELETE OR UPDATE ON public.cash_reports FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('report_id');


--
-- TOC entry 5196 (class 2620 OID 17445)
-- Name: discounts trg_audit_discounts; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_discounts AFTER INSERT OR DELETE OR UPDATE ON public.discounts FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('discount_id');


--
-- TOC entry 5208 (class 2620 OID 17446)
-- Name: expenses trg_audit_expenses; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_expenses AFTER INSERT OR DELETE OR UPDATE ON public.expenses FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('expense_id');


--
-- TOC entry 5192 (class 2620 OID 17449)
-- Name: ingredients trg_audit_ingr_ins; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_ingr_ins AFTER INSERT OR DELETE ON public.ingredients FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('ingredient_id');


--
-- TOC entry 5193 (class 2620 OID 17450)
-- Name: ingredients trg_audit_ingr_upd; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_ingr_upd AFTER UPDATE ON public.ingredients FOR EACH ROW WHEN ((((old.ingredient_name)::text IS DISTINCT FROM (new.ingredient_name)::text) OR (old.reorder_level IS DISTINCT FROM new.reorder_level) OR (old.cost_per_unit IS DISTINCT FROM new.cost_per_unit))) EXECUTE FUNCTION public.fn_trg_audit('ingredient_id');


--
-- TOC entry 5191 (class 2620 OID 17443)
-- Name: menu_items trg_audit_menu; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_menu AFTER INSERT OR DELETE OR UPDATE ON public.menu_items FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('item_id');


--
-- TOC entry 5197 (class 2620 OID 17451)
-- Name: orders trg_audit_orders; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_orders AFTER UPDATE ON public.orders FOR EACH ROW WHEN (((old.status)::text IS DISTINCT FROM (new.status)::text)) EXECUTE FUNCTION public.fn_trg_audit('order_id');


--
-- TOC entry 5207 (class 2620 OID 17447)
-- Name: payments trg_audit_payments; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_payments AFTER INSERT OR DELETE OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('payment_id');


--
-- TOC entry 5190 (class 2620 OID 17442)
-- Name: users trg_audit_users; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_audit_users AFTER INSERT OR DELETE OR UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.fn_trg_audit('user_id');


--
-- TOC entry 5206 (class 2620 OID 17463)
-- Name: order_item_addons trg_deduct_addon; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_deduct_addon AFTER INSERT ON public.order_item_addons FOR EACH ROW EXECUTE FUNCTION public.fn_trg_deduct_addon();


--
-- TOC entry 5202 (class 2620 OID 17461)
-- Name: order_items trg_deduct_item; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_deduct_item AFTER INSERT ON public.order_items FOR EACH ROW EXECUTE FUNCTION public.fn_trg_deduct_item();


--
-- TOC entry 5203 (class 2620 OID 17453)
-- Name: order_items trg_line_total; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_line_total BEFORE INSERT OR UPDATE ON public.order_items FOR EACH ROW EXECUTE FUNCTION public.fn_trg_line_total();


--
-- TOC entry 5194 (class 2620 OID 17467)
-- Name: ingredients trg_low_stock; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_low_stock AFTER UPDATE OF stock_qty ON public.ingredients FOR EACH ROW WHEN (((new.stock_qty <= new.reorder_level) AND (old.stock_qty > old.reorder_level))) EXECUTE FUNCTION public.fn_trg_low_stock();


--
-- TOC entry 5198 (class 2620 OID 17469)
-- Name: orders trg_notify_order; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_notify_order AFTER INSERT OR UPDATE OF status ON public.orders FOR EACH ROW EXECUTE FUNCTION public.fn_trg_notify_order();


--
-- TOC entry 5199 (class 2620 OID 17440)
-- Name: orders trg_order_no; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_order_no BEFORE INSERT ON public.orders FOR EACH ROW EXECUTE FUNCTION public.fn_trg_order_no();


--
-- TOC entry 5204 (class 2620 OID 17457)
-- Name: order_items trg_order_total; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_order_total AFTER INSERT OR DELETE OR UPDATE ON public.order_items FOR EACH ROW EXECUTE FUNCTION public.fn_trg_order_total();


--
-- TOC entry 5200 (class 2620 OID 17465)
-- Name: orders trg_restore_stock; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_restore_stock AFTER UPDATE OF status ON public.orders FOR EACH ROW WHEN ((((new.status)::text = 'voided'::text) AND ((old.status)::text <> 'voided'::text))) EXECUTE FUNCTION public.fn_trg_restore_stock();


--
-- TOC entry 5201 (class 2620 OID 17459)
-- Name: orders trg_status_guard; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER trg_status_guard BEFORE UPDATE OF status ON public.orders FOR EACH ROW WHEN (((old.status)::text IS DISTINCT FROM (new.status)::text)) EXECUTE FUNCTION public.fn_trg_status_guard();


--
-- TOC entry 5174 (class 2606 OID 17170)
-- Name: addons addons_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.addons
    ADD CONSTRAINT addons_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.categories(category_id);


--
-- TOC entry 5175 (class 2606 OID 17175)
-- Name: addons addons_ingredient_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.addons
    ADD CONSTRAINT addons_ingredient_id_fkey FOREIGN KEY (ingredient_id) REFERENCES public.ingredients(ingredient_id);


--
-- TOC entry 5189 (class 2606 OID 17397)
-- Name: cash_reports cash_reports_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.cash_reports
    ADD CONSTRAINT cash_reports_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(user_id);


--
-- TOC entry 5176 (class 2606 OID 17197)
-- Name: discounts discounts_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.discounts
    ADD CONSTRAINT discounts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(user_id);


--
-- TOC entry 5188 (class 2606 OID 17374)
-- Name: expenses expenses_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.expenses
    ADD CONSTRAINT expenses_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(user_id);


--
-- TOC entry 5185 (class 2606 OID 17345)
-- Name: inventory_logs inventory_logs_ingredient_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.inventory_logs
    ADD CONSTRAINT inventory_logs_ingredient_id_fkey FOREIGN KEY (ingredient_id) REFERENCES public.ingredients(ingredient_id);


--
-- TOC entry 5186 (class 2606 OID 17355)
-- Name: inventory_logs inventory_logs_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.inventory_logs
    ADD CONSTRAINT inventory_logs_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.orders(order_id);


--
-- TOC entry 5187 (class 2606 OID 17350)
-- Name: inventory_logs inventory_logs_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.inventory_logs
    ADD CONSTRAINT inventory_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(user_id);


--
-- TOC entry 5171 (class 2606 OID 17107)
-- Name: menu_items menu_items_category_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.menu_items
    ADD CONSTRAINT menu_items_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.categories(category_id);


--
-- TOC entry 5182 (class 2606 OID 17295)
-- Name: order_item_addons order_item_addons_addon_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_item_addons
    ADD CONSTRAINT order_item_addons_addon_id_fkey FOREIGN KEY (addon_id) REFERENCES public.addons(addon_id);


--
-- TOC entry 5183 (class 2606 OID 17290)
-- Name: order_item_addons order_item_addons_order_item_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_item_addons
    ADD CONSTRAINT order_item_addons_order_item_id_fkey FOREIGN KEY (order_item_id) REFERENCES public.order_items(order_item_id) ON DELETE CASCADE;


--
-- TOC entry 5180 (class 2606 OID 17269)
-- Name: order_items order_items_item_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_items
    ADD CONSTRAINT order_items_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.menu_items(item_id);


--
-- TOC entry 5181 (class 2606 OID 17264)
-- Name: order_items order_items_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.order_items
    ADD CONSTRAINT order_items_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.orders(order_id) ON DELETE CASCADE;


--
-- TOC entry 5177 (class 2606 OID 17239)
-- Name: orders orders_discount_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_discount_id_fkey FOREIGN KEY (discount_id) REFERENCES public.discounts(discount_id);


--
-- TOC entry 5178 (class 2606 OID 17234)
-- Name: orders orders_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(user_id);


--
-- TOC entry 5179 (class 2606 OID 17244)
-- Name: orders orders_voided_by_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.orders
    ADD CONSTRAINT orders_voided_by_user_id_fkey FOREIGN KEY (voided_by_user_id) REFERENCES public.users(user_id);


--
-- TOC entry 5184 (class 2606 OID 17323)
-- Name: payments payments_order_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_order_id_fkey FOREIGN KEY (order_id) REFERENCES public.orders(order_id);


--
-- TOC entry 5172 (class 2606 OID 17146)
-- Name: recipes recipes_ingredient_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.recipes
    ADD CONSTRAINT recipes_ingredient_id_fkey FOREIGN KEY (ingredient_id) REFERENCES public.ingredients(ingredient_id);


--
-- TOC entry 5173 (class 2606 OID 17141)
-- Name: recipes recipes_item_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.recipes
    ADD CONSTRAINT recipes_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.menu_items(item_id) ON DELETE CASCADE;


--
-- TOC entry 5391 (class 0 OID 0)
-- Dependencies: 6
-- Name: SCHEMA public; Type: ACL; Schema: -; Owner: pg_database_owner
--

REVOKE USAGE ON SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO nomi_owner;
GRANT USAGE ON SCHEMA public TO nomi_cashier;
GRANT USAGE ON SCHEMA public TO nomi_kitchen;
GRANT USAGE ON SCHEMA public TO nomi_auth;


--
-- TOC entry 5393 (class 0 OID 0)
-- Dependencies: 312
-- Name: FUNCTION armor(bytea); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.armor(bytea) FROM PUBLIC;


--
-- TOC entry 5394 (class 0 OID 0)
-- Dependencies: 287
-- Name: FUNCTION armor(bytea, text[], text[]); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.armor(bytea, text[], text[]) FROM PUBLIC;


--
-- TOC entry 5395 (class 0 OID 0)
-- Dependencies: 292
-- Name: FUNCTION crypt(text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.crypt(text, text) FROM PUBLIC;


--
-- TOC entry 5396 (class 0 OID 0)
-- Dependencies: 298
-- Name: FUNCTION dearmor(text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.dearmor(text) FROM PUBLIC;


--
-- TOC entry 5397 (class 0 OID 0)
-- Dependencies: 251
-- Name: FUNCTION decrypt(bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.decrypt(bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5398 (class 0 OID 0)
-- Dependencies: 299
-- Name: FUNCTION decrypt_iv(bytea, bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.decrypt_iv(bytea, bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5399 (class 0 OID 0)
-- Dependencies: 293
-- Name: FUNCTION digest(bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.digest(bytea, text) FROM PUBLIC;


--
-- TOC entry 5400 (class 0 OID 0)
-- Dependencies: 264
-- Name: FUNCTION digest(text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.digest(text, text) FROM PUBLIC;


--
-- TOC entry 5401 (class 0 OID 0)
-- Dependencies: 306
-- Name: FUNCTION encrypt(bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.encrypt(bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5402 (class 0 OID 0)
-- Dependencies: 271
-- Name: FUNCTION encrypt_iv(bytea, bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.encrypt_iv(bytea, bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5403 (class 0 OID 0)
-- Dependencies: 338
-- Name: FUNCTION fips_mode(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fips_mode() FROM PUBLIC;


--
-- TOC entry 5404 (class 0 OID 0)
-- Dependencies: 342
-- Name: FUNCTION fn_addon_sales(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_addon_sales(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_addon_sales(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5405 (class 0 OID 0)
-- Dependencies: 300
-- Name: FUNCTION fn_assert_role(p_user_id integer, p_roles text[]); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_assert_role(p_user_id integer, p_roles text[]) FROM PUBLIC;


--
-- TOC entry 5406 (class 0 OID 0)
-- Dependencies: 253
-- Name: FUNCTION fn_audit_report(p_from date, p_to date, p_table character varying, p_limit integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_audit_report(p_from date, p_to date, p_table character varying, p_limit integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_audit_report(p_from date, p_to date, p_table character varying, p_limit integer) TO nomi_owner;


--
-- TOC entry 5407 (class 0 OID 0)
-- Dependencies: 289
-- Name: FUNCTION fn_best_sellers(p_from date, p_to date, p_limit integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_best_sellers(p_from date, p_to date, p_limit integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_best_sellers(p_from date, p_to date, p_limit integer) TO nomi_owner;


--
-- TOC entry 5408 (class 0 OID 0)
-- Dependencies: 320
-- Name: FUNCTION fn_calculate_order_total(p_order_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_calculate_order_total(p_order_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_calculate_order_total(p_order_id integer) TO nomi_cashier;


--
-- TOC entry 5409 (class 0 OID 0)
-- Dependencies: 355
-- Name: FUNCTION fn_cash_expected(p_user_id integer, p_date date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_cash_expected(p_user_id integer, p_date date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_cash_expected(p_user_id integer, p_date date) TO nomi_cashier;


--
-- TOC entry 5410 (class 0 OID 0)
-- Dependencies: 359
-- Name: FUNCTION fn_cash_reports(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_cash_reports(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_cash_reports(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5411 (class 0 OID 0)
-- Dependencies: 334
-- Name: FUNCTION fn_discount_amount(p_discount_id integer, p_subtotal numeric); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_discount_amount(p_discount_id integer, p_subtotal numeric) FROM PUBLIC;


--
-- TOC entry 5412 (class 0 OID 0)
-- Dependencies: 367
-- Name: FUNCTION fn_get_addons(p_item_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_get_addons(p_item_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_get_addons(p_item_id integer) TO nomi_cashier;


--
-- TOC entry 5413 (class 0 OID 0)
-- Dependencies: 263
-- Name: FUNCTION fn_get_discounts(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_get_discounts() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_get_discounts() TO nomi_cashier;


--
-- TOC entry 5414 (class 0 OID 0)
-- Dependencies: 319
-- Name: FUNCTION fn_get_menu(p_category_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_get_menu(p_category_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_get_menu(p_category_id integer) TO nomi_cashier;


--
-- TOC entry 5415 (class 0 OID 0)
-- Dependencies: 291
-- Name: FUNCTION fn_item_cost(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_item_cost() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_item_cost() TO nomi_owner;


--
-- TOC entry 5416 (class 0 OID 0)
-- Dependencies: 273
-- Name: FUNCTION fn_kitchen_queue(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_kitchen_queue() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_kitchen_queue() TO nomi_cashier;
GRANT ALL ON FUNCTION public.fn_kitchen_queue() TO nomi_kitchen;


--
-- TOC entry 5417 (class 0 OID 0)
-- Dependencies: 255
-- Name: FUNCTION fn_list_addons(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_addons() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_addons() TO nomi_owner;


--
-- TOC entry 5418 (class 0 OID 0)
-- Dependencies: 307
-- Name: FUNCTION fn_list_categories(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_categories() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_categories() TO nomi_cashier;
GRANT ALL ON FUNCTION public.fn_list_categories() TO nomi_owner;


--
-- TOC entry 5419 (class 0 OID 0)
-- Dependencies: 350
-- Name: FUNCTION fn_list_discounts(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_discounts() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_discounts() TO nomi_owner;


--
-- TOC entry 5420 (class 0 OID 0)
-- Dependencies: 262
-- Name: FUNCTION fn_list_expenses(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_expenses(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_expenses(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5421 (class 0 OID 0)
-- Dependencies: 252
-- Name: FUNCTION fn_list_ingredients(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_ingredients() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_ingredients() TO nomi_owner;


--
-- TOC entry 5422 (class 0 OID 0)
-- Dependencies: 366
-- Name: FUNCTION fn_list_menu(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_menu() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_menu() TO nomi_owner;


--
-- TOC entry 5423 (class 0 OID 0)
-- Dependencies: 258
-- Name: FUNCTION fn_list_recipe(p_item_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_recipe(p_item_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_recipe(p_item_id integer) TO nomi_owner;


--
-- TOC entry 5424 (class 0 OID 0)
-- Dependencies: 304
-- Name: FUNCTION fn_list_users(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_list_users() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_list_users() TO nomi_owner;


--
-- TOC entry 5425 (class 0 OID 0)
-- Dependencies: 260
-- Name: FUNCTION fn_login(p_username character varying, p_password text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_login(p_username character varying, p_password text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_login(p_username character varying, p_password text) TO nomi_auth;


--
-- TOC entry 5426 (class 0 OID 0)
-- Dependencies: 305
-- Name: FUNCTION fn_low_stock(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_low_stock() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_low_stock() TO nomi_cashier;
GRANT ALL ON FUNCTION public.fn_low_stock() TO nomi_kitchen;


--
-- TOC entry 5427 (class 0 OID 0)
-- Dependencies: 332
-- Name: FUNCTION fn_order_details(p_order_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_order_details(p_order_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_order_details(p_order_id integer) TO nomi_cashier;
GRANT ALL ON FUNCTION public.fn_order_details(p_order_id integer) TO nomi_kitchen;


--
-- TOC entry 5428 (class 0 OID 0)
-- Dependencies: 348
-- Name: FUNCTION fn_order_ingredient_usage(p_order_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_order_ingredient_usage(p_order_id integer) FROM PUBLIC;


--
-- TOC entry 5429 (class 0 OID 0)
-- Dependencies: 330
-- Name: FUNCTION fn_order_summary(p_order_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_order_summary(p_order_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_order_summary(p_order_id integer) TO nomi_cashier;


--
-- TOC entry 5430 (class 0 OID 0)
-- Dependencies: 261
-- Name: FUNCTION fn_orders_count(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_orders_count() FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_orders_count() TO nomi_owner;


--
-- TOC entry 5431 (class 0 OID 0)
-- Dependencies: 313
-- Name: FUNCTION fn_orders_page(p_limit integer, p_offset integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_orders_page(p_limit integer, p_offset integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_orders_page(p_limit integer, p_offset integer) TO nomi_owner;


--
-- TOC entry 5432 (class 0 OID 0)
-- Dependencies: 268
-- Name: FUNCTION fn_preview_order(p_items jsonb, p_discount_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_preview_order(p_items jsonb, p_discount_id integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_preview_order(p_items jsonb, p_discount_id integer) TO nomi_cashier;


--
-- TOC entry 5433 (class 0 OID 0)
-- Dependencies: 344
-- Name: FUNCTION fn_profit_report(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_profit_report(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_profit_report(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5434 (class 0 OID 0)
-- Dependencies: 329
-- Name: FUNCTION fn_sales_by_category(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_sales_by_category(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_sales_by_category(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5435 (class 0 OID 0)
-- Dependencies: 372
-- Name: FUNCTION fn_sales_by_hour(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_sales_by_hour(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_sales_by_hour(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5436 (class 0 OID 0)
-- Dependencies: 337
-- Name: FUNCTION fn_sales_by_order_type(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_sales_by_order_type(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_sales_by_order_type(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5437 (class 0 OID 0)
-- Dependencies: 279
-- Name: FUNCTION fn_sales_by_payment(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_sales_by_payment(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_sales_by_payment(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5438 (class 0 OID 0)
-- Dependencies: 339
-- Name: FUNCTION fn_sales_report(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_sales_report(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_sales_report(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5439 (class 0 OID 0)
-- Dependencies: 358
-- Name: FUNCTION fn_search_menu(p_keyword text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_search_menu(p_keyword text) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_search_menu(p_keyword text) TO nomi_cashier;


--
-- TOC entry 5440 (class 0 OID 0)
-- Dependencies: 286
-- Name: FUNCTION fn_search_orders(p_order_no character varying, p_status character varying, p_from date, p_to date, p_limit integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_search_orders(p_order_no character varying, p_status character varying, p_from date, p_to date, p_limit integer) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_search_orders(p_order_no character varying, p_status character varying, p_from date, p_to date, p_limit integer) TO nomi_cashier;


--
-- TOC entry 5441 (class 0 OID 0)
-- Dependencies: 295
-- Name: FUNCTION fn_stock_count_variance(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_stock_count_variance(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_stock_count_variance(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5442 (class 0 OID 0)
-- Dependencies: 282
-- Name: FUNCTION fn_trg_addon_recalc(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_addon_recalc() FROM PUBLIC;


--
-- TOC entry 5443 (class 0 OID 0)
-- Dependencies: 302
-- Name: FUNCTION fn_trg_audit(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_audit() FROM PUBLIC;


--
-- TOC entry 5444 (class 0 OID 0)
-- Dependencies: 254
-- Name: FUNCTION fn_trg_deduct_addon(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_deduct_addon() FROM PUBLIC;


--
-- TOC entry 5445 (class 0 OID 0)
-- Dependencies: 363
-- Name: FUNCTION fn_trg_deduct_item(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_deduct_item() FROM PUBLIC;


--
-- TOC entry 5446 (class 0 OID 0)
-- Dependencies: 346
-- Name: FUNCTION fn_trg_line_total(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_line_total() FROM PUBLIC;


--
-- TOC entry 5447 (class 0 OID 0)
-- Dependencies: 316
-- Name: FUNCTION fn_trg_low_stock(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_low_stock() FROM PUBLIC;


--
-- TOC entry 5448 (class 0 OID 0)
-- Dependencies: 333
-- Name: FUNCTION fn_trg_notify_order(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_notify_order() FROM PUBLIC;


--
-- TOC entry 5449 (class 0 OID 0)
-- Dependencies: 365
-- Name: FUNCTION fn_trg_order_no(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_order_no() FROM PUBLIC;


--
-- TOC entry 5450 (class 0 OID 0)
-- Dependencies: 361
-- Name: FUNCTION fn_trg_order_total(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_order_total() FROM PUBLIC;


--
-- TOC entry 5451 (class 0 OID 0)
-- Dependencies: 352
-- Name: FUNCTION fn_trg_restore_stock(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_restore_stock() FROM PUBLIC;


--
-- TOC entry 5452 (class 0 OID 0)
-- Dependencies: 326
-- Name: FUNCTION fn_trg_status_guard(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_trg_status_guard() FROM PUBLIC;


--
-- TOC entry 5453 (class 0 OID 0)
-- Dependencies: 265
-- Name: FUNCTION fn_voided_orders(p_from date, p_to date); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.fn_voided_orders(p_from date, p_to date) FROM PUBLIC;
GRANT ALL ON FUNCTION public.fn_voided_orders(p_from date, p_to date) TO nomi_owner;


--
-- TOC entry 5454 (class 0 OID 0)
-- Dependencies: 301
-- Name: FUNCTION gen_random_bytes(integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.gen_random_bytes(integer) FROM PUBLIC;


--
-- TOC entry 5455 (class 0 OID 0)
-- Dependencies: 318
-- Name: FUNCTION gen_random_uuid(); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.gen_random_uuid() FROM PUBLIC;


--
-- TOC entry 5456 (class 0 OID 0)
-- Dependencies: 309
-- Name: FUNCTION gen_salt(text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.gen_salt(text) FROM PUBLIC;


--
-- TOC entry 5457 (class 0 OID 0)
-- Dependencies: 370
-- Name: FUNCTION gen_salt(text, integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.gen_salt(text, integer) FROM PUBLIC;


--
-- TOC entry 5458 (class 0 OID 0)
-- Dependencies: 325
-- Name: FUNCTION hmac(bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.hmac(bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5459 (class 0 OID 0)
-- Dependencies: 341
-- Name: FUNCTION hmac(text, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.hmac(text, text, text) FROM PUBLIC;


--
-- TOC entry 5460 (class 0 OID 0)
-- Dependencies: 275
-- Name: FUNCTION pgp_armor_headers(text, OUT key text, OUT value text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_armor_headers(text, OUT key text, OUT value text) FROM PUBLIC;


--
-- TOC entry 5461 (class 0 OID 0)
-- Dependencies: 364
-- Name: FUNCTION pgp_key_id(bytea); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_key_id(bytea) FROM PUBLIC;


--
-- TOC entry 5462 (class 0 OID 0)
-- Dependencies: 281
-- Name: FUNCTION pgp_pub_decrypt(bytea, bytea); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_decrypt(bytea, bytea) FROM PUBLIC;


--
-- TOC entry 5463 (class 0 OID 0)
-- Dependencies: 288
-- Name: FUNCTION pgp_pub_decrypt(bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_decrypt(bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5464 (class 0 OID 0)
-- Dependencies: 353
-- Name: FUNCTION pgp_pub_decrypt(bytea, bytea, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_decrypt(bytea, bytea, text, text) FROM PUBLIC;


--
-- TOC entry 5465 (class 0 OID 0)
-- Dependencies: 368
-- Name: FUNCTION pgp_pub_decrypt_bytea(bytea, bytea); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_decrypt_bytea(bytea, bytea) FROM PUBLIC;


--
-- TOC entry 5466 (class 0 OID 0)
-- Dependencies: 331
-- Name: FUNCTION pgp_pub_decrypt_bytea(bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_decrypt_bytea(bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5467 (class 0 OID 0)
-- Dependencies: 327
-- Name: FUNCTION pgp_pub_decrypt_bytea(bytea, bytea, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_decrypt_bytea(bytea, bytea, text, text) FROM PUBLIC;


--
-- TOC entry 5468 (class 0 OID 0)
-- Dependencies: 323
-- Name: FUNCTION pgp_pub_encrypt(text, bytea); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_encrypt(text, bytea) FROM PUBLIC;


--
-- TOC entry 5469 (class 0 OID 0)
-- Dependencies: 351
-- Name: FUNCTION pgp_pub_encrypt(text, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_encrypt(text, bytea, text) FROM PUBLIC;


--
-- TOC entry 5470 (class 0 OID 0)
-- Dependencies: 315
-- Name: FUNCTION pgp_pub_encrypt_bytea(bytea, bytea); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_encrypt_bytea(bytea, bytea) FROM PUBLIC;


--
-- TOC entry 5471 (class 0 OID 0)
-- Dependencies: 278
-- Name: FUNCTION pgp_pub_encrypt_bytea(bytea, bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_pub_encrypt_bytea(bytea, bytea, text) FROM PUBLIC;


--
-- TOC entry 5472 (class 0 OID 0)
-- Dependencies: 328
-- Name: FUNCTION pgp_sym_decrypt(bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_decrypt(bytea, text) FROM PUBLIC;


--
-- TOC entry 5473 (class 0 OID 0)
-- Dependencies: 317
-- Name: FUNCTION pgp_sym_decrypt(bytea, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_decrypt(bytea, text, text) FROM PUBLIC;


--
-- TOC entry 5474 (class 0 OID 0)
-- Dependencies: 277
-- Name: FUNCTION pgp_sym_decrypt_bytea(bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_decrypt_bytea(bytea, text) FROM PUBLIC;


--
-- TOC entry 5475 (class 0 OID 0)
-- Dependencies: 280
-- Name: FUNCTION pgp_sym_decrypt_bytea(bytea, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_decrypt_bytea(bytea, text, text) FROM PUBLIC;


--
-- TOC entry 5476 (class 0 OID 0)
-- Dependencies: 324
-- Name: FUNCTION pgp_sym_encrypt(text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_encrypt(text, text) FROM PUBLIC;


--
-- TOC entry 5477 (class 0 OID 0)
-- Dependencies: 269
-- Name: FUNCTION pgp_sym_encrypt(text, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_encrypt(text, text, text) FROM PUBLIC;


--
-- TOC entry 5478 (class 0 OID 0)
-- Dependencies: 283
-- Name: FUNCTION pgp_sym_encrypt_bytea(bytea, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_encrypt_bytea(bytea, text) FROM PUBLIC;


--
-- TOC entry 5479 (class 0 OID 0)
-- Dependencies: 310
-- Name: FUNCTION pgp_sym_encrypt_bytea(bytea, text, text); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON FUNCTION public.pgp_sym_encrypt_bytea(bytea, text, text) FROM PUBLIC;


--
-- TOC entry 5480 (class 0 OID 0)
-- Dependencies: 345
-- Name: PROCEDURE sp_add_order_items(IN p_order_id integer, IN p_items jsonb); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_add_order_items(IN p_order_id integer, IN p_items jsonb) FROM PUBLIC;


--
-- TOC entry 5481 (class 0 OID 0)
-- Dependencies: 256
-- Name: PROCEDURE sp_count_stock(IN p_ingredient_id integer, IN p_actual_qty numeric, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_count_stock(IN p_ingredient_id integer, IN p_actual_qty numeric, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_count_stock(IN p_ingredient_id integer, IN p_actual_qty numeric, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5482 (class 0 OID 0)
-- Dependencies: 272
-- Name: PROCEDURE sp_create_addon(IN p_category_id integer, IN p_addon_name character varying, IN p_price numeric, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer, INOUT p_addon_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_addon(IN p_category_id integer, IN p_addon_name character varying, IN p_price numeric, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer, INOUT p_addon_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_addon(IN p_category_id integer, IN p_addon_name character varying, IN p_price numeric, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer, INOUT p_addon_id integer) TO nomi_owner;


--
-- TOC entry 5483 (class 0 OID 0)
-- Dependencies: 285
-- Name: PROCEDURE sp_create_cash_report(IN p_user_id integer, IN p_report_date date, IN p_actual_cash numeric, INOUT p_report_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_cash_report(IN p_user_id integer, IN p_report_date date, IN p_actual_cash numeric, INOUT p_report_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_cash_report(IN p_user_id integer, IN p_report_date date, IN p_actual_cash numeric, INOUT p_report_id integer) TO nomi_cashier;


--
-- TOC entry 5484 (class 0 OID 0)
-- Dependencies: 340
-- Name: PROCEDURE sp_create_discount(IN p_user_id integer, IN p_name character varying, IN p_type character varying, IN p_value numeric, INOUT p_discount_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_discount(IN p_user_id integer, IN p_name character varying, IN p_type character varying, IN p_value numeric, INOUT p_discount_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_discount(IN p_user_id integer, IN p_name character varying, IN p_type character varying, IN p_value numeric, INOUT p_discount_id integer) TO nomi_owner;


--
-- TOC entry 5485 (class 0 OID 0)
-- Dependencies: 270
-- Name: PROCEDURE sp_create_expense(IN p_user_id integer, IN p_category character varying, IN p_description character varying, IN p_amount numeric, IN p_expense_date date, INOUT p_expense_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_expense(IN p_user_id integer, IN p_category character varying, IN p_description character varying, IN p_amount numeric, IN p_expense_date date, INOUT p_expense_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_expense(IN p_user_id integer, IN p_category character varying, IN p_description character varying, IN p_amount numeric, IN p_expense_date date, INOUT p_expense_id integer) TO nomi_owner;


--
-- TOC entry 5486 (class 0 OID 0)
-- Dependencies: 322
-- Name: PROCEDURE sp_create_ingredient(IN p_name character varying, IN p_unit character varying, IN p_stock_qty numeric, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer, INOUT p_ingredient_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_ingredient(IN p_name character varying, IN p_unit character varying, IN p_stock_qty numeric, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer, INOUT p_ingredient_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_ingredient(IN p_name character varying, IN p_unit character varying, IN p_stock_qty numeric, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer, INOUT p_ingredient_id integer) TO nomi_owner;


--
-- TOC entry 5487 (class 0 OID 0)
-- Dependencies: 297
-- Name: PROCEDURE sp_create_menu_item(IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_user_id integer, INOUT p_item_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_menu_item(IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_user_id integer, INOUT p_item_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_menu_item(IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_user_id integer, INOUT p_item_id integer) TO nomi_owner;


--
-- TOC entry 5488 (class 0 OID 0)
-- Dependencies: 311
-- Name: PROCEDURE sp_create_order(IN p_user_id integer, IN p_order_type character varying, IN p_discount_id integer, IN p_items jsonb, IN p_payment_method character varying, IN p_amount_paid numeric, IN p_provider_ref character varying, IN p_client_uuid uuid, IN p_is_offline boolean, IN p_created_at timestamp with time zone, IN p_order_no character varying, INOUT p_order_id integer, INOUT p_change numeric); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_order(IN p_user_id integer, IN p_order_type character varying, IN p_discount_id integer, IN p_items jsonb, IN p_payment_method character varying, IN p_amount_paid numeric, IN p_provider_ref character varying, IN p_client_uuid uuid, IN p_is_offline boolean, IN p_created_at timestamp with time zone, IN p_order_no character varying, INOUT p_order_id integer, INOUT p_change numeric) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_order(IN p_user_id integer, IN p_order_type character varying, IN p_discount_id integer, IN p_items jsonb, IN p_payment_method character varying, IN p_amount_paid numeric, IN p_provider_ref character varying, IN p_client_uuid uuid, IN p_is_offline boolean, IN p_created_at timestamp with time zone, IN p_order_no character varying, INOUT p_order_id integer, INOUT p_change numeric) TO nomi_cashier;


--
-- TOC entry 5489 (class 0 OID 0)
-- Dependencies: 349
-- Name: PROCEDURE sp_create_user(IN p_admin_id integer, IN p_full_name character varying, IN p_username character varying, IN p_password text, IN p_role character varying, INOUT p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_create_user(IN p_admin_id integer, IN p_full_name character varying, IN p_username character varying, IN p_password text, IN p_role character varying, INOUT p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_create_user(IN p_admin_id integer, IN p_full_name character varying, IN p_username character varying, IN p_password text, IN p_role character varying, INOUT p_user_id integer) TO nomi_owner;


--
-- TOC entry 5490 (class 0 OID 0)
-- Dependencies: 290
-- Name: PROCEDURE sp_deactivate_user(IN p_user_id integer, IN p_admin_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_deactivate_user(IN p_user_id integer, IN p_admin_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_deactivate_user(IN p_user_id integer, IN p_admin_id integer) TO nomi_owner;


--
-- TOC entry 5491 (class 0 OID 0)
-- Dependencies: 296
-- Name: PROCEDURE sp_delete_discount(IN p_discount_id integer, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_delete_discount(IN p_discount_id integer, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_delete_discount(IN p_discount_id integer, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5492 (class 0 OID 0)
-- Dependencies: 267
-- Name: PROCEDURE sp_delete_expense(IN p_expense_id integer, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_delete_expense(IN p_expense_id integer, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_delete_expense(IN p_expense_id integer, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5493 (class 0 OID 0)
-- Dependencies: 308
-- Name: PROCEDURE sp_delete_menu_item(IN p_item_id integer, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_delete_menu_item(IN p_item_id integer, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_delete_menu_item(IN p_item_id integer, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5494 (class 0 OID 0)
-- Dependencies: 266
-- Name: PROCEDURE sp_record_waste(IN p_ingredient_id integer, IN p_quantity numeric, IN p_cause character varying, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_record_waste(IN p_ingredient_id integer, IN p_quantity numeric, IN p_cause character varying, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_record_waste(IN p_ingredient_id integer, IN p_quantity numeric, IN p_cause character varying, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5495 (class 0 OID 0)
-- Dependencies: 303
-- Name: PROCEDURE sp_remove_recipe_line(IN p_item_id integer, IN p_ingredient_id integer, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_remove_recipe_line(IN p_item_id integer, IN p_ingredient_id integer, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_remove_recipe_line(IN p_item_id integer, IN p_ingredient_id integer, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5496 (class 0 OID 0)
-- Dependencies: 347
-- Name: PROCEDURE sp_set_recipe(IN p_item_id integer, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_set_recipe(IN p_item_id integer, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_set_recipe(IN p_item_id integer, IN p_ingredient_id integer, IN p_qty_used numeric, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5497 (class 0 OID 0)
-- Dependencies: 321
-- Name: PROCEDURE sp_stock_in(IN p_ingredient_id integer, IN p_quantity numeric, IN p_unit_cost numeric, IN p_supplier character varying, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_stock_in(IN p_ingredient_id integer, IN p_quantity numeric, IN p_unit_cost numeric, IN p_supplier character varying, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_stock_in(IN p_ingredient_id integer, IN p_quantity numeric, IN p_unit_cost numeric, IN p_supplier character varying, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5498 (class 0 OID 0)
-- Dependencies: 274
-- Name: PROCEDURE sp_update_addon(IN p_addon_id integer, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_update_addon(IN p_addon_id integer, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_update_addon(IN p_addon_id integer, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5499 (class 0 OID 0)
-- Dependencies: 276
-- Name: PROCEDURE sp_update_discount(IN p_discount_id integer, IN p_user_id integer, IN p_name character varying, IN p_value numeric, IN p_is_active boolean); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_update_discount(IN p_discount_id integer, IN p_user_id integer, IN p_name character varying, IN p_value numeric, IN p_is_active boolean) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_update_discount(IN p_discount_id integer, IN p_user_id integer, IN p_name character varying, IN p_value numeric, IN p_is_active boolean) TO nomi_owner;


--
-- TOC entry 5500 (class 0 OID 0)
-- Dependencies: 336
-- Name: PROCEDURE sp_update_ingredient(IN p_ingredient_id integer, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_update_ingredient(IN p_ingredient_id integer, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_update_ingredient(IN p_ingredient_id integer, IN p_reorder_level numeric, IN p_cost_per_unit numeric, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5501 (class 0 OID 0)
-- Dependencies: 335
-- Name: PROCEDURE sp_update_menu_item(IN p_item_id integer, IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_update_menu_item(IN p_item_id integer, IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_update_menu_item(IN p_item_id integer, IN p_category_id integer, IN p_item_name character varying, IN p_price numeric, IN p_is_available boolean, IN p_user_id integer) TO nomi_owner;


--
-- TOC entry 5502 (class 0 OID 0)
-- Dependencies: 362
-- Name: PROCEDURE sp_update_order_status(IN p_order_id integer, IN p_new_status character varying, IN p_user_id integer); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_update_order_status(IN p_order_id integer, IN p_new_status character varying, IN p_user_id integer) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_update_order_status(IN p_order_id integer, IN p_new_status character varying, IN p_user_id integer) TO nomi_cashier;
GRANT ALL ON PROCEDURE public.sp_update_order_status(IN p_order_id integer, IN p_new_status character varying, IN p_user_id integer) TO nomi_kitchen;


--
-- TOC entry 5503 (class 0 OID 0)
-- Dependencies: 360
-- Name: PROCEDURE sp_void_order(IN p_order_id integer, IN p_user_id integer, IN p_reason character varying); Type: ACL; Schema: public; Owner: postgres
--

REVOKE ALL ON PROCEDURE public.sp_void_order(IN p_order_id integer, IN p_user_id integer, IN p_reason character varying) FROM PUBLIC;
GRANT ALL ON PROCEDURE public.sp_void_order(IN p_order_id integer, IN p_user_id integer, IN p_reason character varying) TO nomi_cashier;


--
-- TOC entry 2235 (class 826 OID 17062)
-- Name: DEFAULT PRIVILEGES FOR FUNCTIONS; Type: DEFAULT ACL; Schema: -; Owner: postgres
--

ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE ALL ON FUNCTIONS FROM PUBLIC;


-- Completed on 2026-12-16 15:16:34

--
-- PostgreSQL database dump complete
--

\unrestrict 4XaV1HKsZa1UoXiGIejcj7hkVfiXAQAmi0FyuH2Utzsf2EblpHl29EbvK7oq0sz

