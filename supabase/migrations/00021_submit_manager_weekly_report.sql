-- Atomic weekly report submission: report + sales lines + stock debit + movements.

CREATE OR REPLACE FUNCTION public.submit_manager_weekly_report(
  p_manager_id UUID,
  p_location_id UUID,
  p_week_start DATE,
  p_week_end DATE,
  p_observations TEXT DEFAULT NULL,
  p_sales JSONB DEFAULT '[]'::jsonb
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_report_id UUID;
  v_sale JSONB;
  v_product_id UUID;
  v_product_name TEXT;
  v_selling_price NUMERIC;
  v_retail_qty INTEGER;
  v_wholesale_qty INTEGER;
  v_wholesale_unit NUMERIC;
  v_sold INTEGER;
  v_stock_id UUID;
  v_stock_qty INTEGER;
  v_retail_revenue NUMERIC := 0;
  v_wholesale_revenue NUMERIC := 0;
  v_line_retail NUMERIC;
  v_line_wholesale NUMERIC;
  v_products_sold INTEGER := 0;
BEGIN
  IF p_manager_id IS NULL OR p_location_id IS NULL THEN
    RAISE EXCEPTION 'Manager et point de vente requis';
  END IF;

  IF p_week_start IS NULL OR p_week_end IS NULL OR p_week_end < p_week_start THEN
    RAISE EXCEPTION 'Dates de semaine invalides';
  END IF;

  IF p_sales IS NULL OR jsonb_typeof(p_sales) <> 'array' OR jsonb_array_length(p_sales) = 0 THEN
    RAISE EXCEPTION 'Au moins une vente est requise';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM user_roles
    WHERE id = p_manager_id AND role = 'manager' AND is_active IS TRUE
  ) THEN
    RAISE EXCEPTION 'Manager invalide ou inactif';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM locations WHERE id = p_location_id) THEN
    RAISE EXCEPTION 'Point de vente introuvable';
  END IF;

  -- Validate stock and compute totals first
  FOR v_sale IN SELECT * FROM jsonb_array_elements(p_sales)
  LOOP
    v_product_id := NULLIF(v_sale->>'erp_product_id', '')::UUID;
    v_retail_qty := COALESCE((v_sale->>'retail_qty')::INTEGER, 0);
    v_wholesale_qty := COALESCE((v_sale->>'wholesale_qty')::INTEGER, 0);
    v_wholesale_unit := COALESCE((v_sale->>'wholesale_unit_price')::NUMERIC, 0);
    v_sold := v_retail_qty + v_wholesale_qty;

    IF v_product_id IS NULL OR v_sold <= 0 THEN
      RAISE EXCEPTION 'Ligne de vente invalide';
    END IF;

    IF v_retail_qty < 0 OR v_wholesale_qty < 0 OR v_wholesale_unit < 0 THEN
      RAISE EXCEPTION 'Quantités / prix négatifs interdits';
    END IF;

    SELECT name, selling_price INTO v_product_name, v_selling_price
    FROM erp_products
    WHERE id = v_product_id;

    IF v_product_name IS NULL THEN
      RAISE EXCEPTION 'Produit introuvable';
    END IF;

    SELECT id, quantity INTO v_stock_id, v_stock_qty
    FROM inventory_stock
    WHERE erp_product_id = v_product_id
      AND location_id = p_location_id
    FOR UPDATE;

    IF v_stock_id IS NULL THEN
      RAISE EXCEPTION 'Stock introuvable pour %', v_product_name;
    END IF;

    IF v_stock_qty < v_sold THEN
      RAISE EXCEPTION 'Stock insuffisant pour % (dispo: %)', v_product_name, v_stock_qty;
    END IF;

    v_line_retail := v_retail_qty * COALESCE(v_selling_price, 0);
    v_line_wholesale := v_wholesale_qty * v_wholesale_unit;
    v_retail_revenue := v_retail_revenue + v_line_retail;
    v_wholesale_revenue := v_wholesale_revenue + v_line_wholesale;
    v_products_sold := v_products_sold + v_sold;
  END LOOP;

  INSERT INTO manager_reports (
    manager_id,
    location_id,
    week_start_date,
    week_end_date,
    products_sold,
    retail_revenue,
    wholesale_revenue,
    total_revenue,
    investment,
    expenses,
    salary,
    rent,
    observations,
    status
  )
  VALUES (
    p_manager_id,
    p_location_id,
    p_week_start,
    p_week_end,
    v_products_sold,
    v_retail_revenue,
    v_wholesale_revenue,
    v_retail_revenue + v_wholesale_revenue,
    0,
    0,
    0,
    0,
    NULLIF(trim(COALESCE(p_observations, '')), ''),
    'submitted'
  )
  RETURNING id INTO v_report_id;

  FOR v_sale IN SELECT * FROM jsonb_array_elements(p_sales)
  LOOP
    v_product_id := (v_sale->>'erp_product_id')::UUID;
    v_retail_qty := COALESCE((v_sale->>'retail_qty')::INTEGER, 0);
    v_wholesale_qty := COALESCE((v_sale->>'wholesale_qty')::INTEGER, 0);
    v_wholesale_unit := COALESCE((v_sale->>'wholesale_unit_price')::NUMERIC, 0);
    v_sold := v_retail_qty + v_wholesale_qty;

    SELECT name, selling_price INTO v_product_name, v_selling_price
    FROM erp_products
    WHERE id = v_product_id;

    SELECT id, quantity INTO v_stock_id, v_stock_qty
    FROM inventory_stock
    WHERE erp_product_id = v_product_id
      AND location_id = p_location_id
    FOR UPDATE;

    v_line_retail := v_retail_qty * COALESCE(v_selling_price, 0);
    v_line_wholesale := v_wholesale_qty * v_wholesale_unit;

    UPDATE inventory_stock
    SET quantity = v_stock_qty - v_sold
    WHERE id = v_stock_id;

    INSERT INTO manager_report_sales (
      report_id,
      erp_product_id,
      retail_qty,
      wholesale_qty,
      wholesale_unit_price,
      wholesale_amount,
      retail_revenue,
      remaining_stock
    )
    VALUES (
      v_report_id,
      v_product_id,
      v_retail_qty,
      v_wholesale_qty,
      v_wholesale_unit,
      v_line_wholesale,
      v_line_retail,
      v_stock_qty - v_sold
    );

    INSERT INTO erp_stock_movements (
      erp_product_id,
      location_id,
      movement_type,
      quantity_change,
      reference_type,
      reference_id,
      notes
    )
    VALUES (
      v_product_id,
      p_location_id,
      'weekly_stock_update',
      -v_sold,
      'report',
      v_report_id,
      'Ventes détail ' || v_retail_qty || ' · gros ' || v_wholesale_qty || ' · ' || v_product_name
    );
  END LOOP;

  RETURN v_report_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.submit_manager_weekly_report(
  UUID, UUID, DATE, DATE, TEXT, JSONB
) TO anon, authenticated;
