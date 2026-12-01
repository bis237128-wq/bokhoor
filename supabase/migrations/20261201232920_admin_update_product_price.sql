CREATE OR REPLACE FUNCTION public.admin_update_product_price(
    p_product_id bigint,
    p_price numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_previous_price numeric;
    v_new_price numeric;
BEGIN
    IF NOT coalesce(public.is_store_admin(), false) THEN
        RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
    END IF;

    IF p_product_id IS NULL OR p_product_id <= 0
       OR p_price IS NULL
       OR p_price <= 0
       OR p_price::text IN ('NaN', 'Infinity', '-Infinity') THEN
        RAISE EXCEPTION 'Product price must be greater than zero'
            USING ERRCODE = '22023';
    END IF;

    SELECT price
      INTO v_previous_price
      FROM public.products
     WHERE id = p_product_id
     FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product not found' USING ERRCODE = 'P0002';
    END IF;

    UPDATE public.products
       SET price = p_price
     WHERE id = p_product_id
    RETURNING price INTO v_new_price;

    RETURN jsonb_build_object(
        'product_id', p_product_id,
        'previous_price', v_previous_price,
        'new_price', v_new_price
    );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_update_product_price(bigint, numeric)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_product_price(bigint, numeric)
    TO authenticated;

NOTIFY pgrst, 'reload schema';
