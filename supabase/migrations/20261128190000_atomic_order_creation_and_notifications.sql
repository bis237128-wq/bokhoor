UPDATE public.orders
   SET order_number = 'BKH-' ||
       floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint::text ||
       '-' || upper(replace(gen_random_uuid()::text, '-', ''))
 WHERE order_number IS NULL
    OR btrim(order_number) = '';

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
          FROM public.orders
         WHERE order_number IS NULL
            OR btrim(order_number) = ''
    ) THEN
        RAISE EXCEPTION 'Cannot add the order_number constraint: empty order references remain.';
    END IF;

    IF EXISTS (
        SELECT 1
          FROM public.orders
         GROUP BY order_number
        HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Cannot add the order_number unique constraint: duplicate order references exist.';
    END IF;
END;
$$;

ALTER TABLE public.orders
    ALTER COLUMN order_number SET NOT NULL;

ALTER TABLE public.orders
    ADD CONSTRAINT orders_order_number_unique UNIQUE (order_number);

CREATE TABLE public.order_notification_tokens (
    order_number text PRIMARY KEY
        REFERENCES public.orders (order_number) ON DELETE CASCADE,
    token text NOT NULL UNIQUE,
    expires_at timestamptz NOT NULL,
    consumed_at timestamptz
);

ALTER TABLE public.order_notification_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.order_notification_tokens FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.order_notification_tokens TO service_role;

CREATE OR REPLACE FUNCTION public.create_order(
    p_customer_name text,
    p_customer_phone text,
    p_customer_address text,
    p_items jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_name text;
    v_phone text;
    v_address text;
    v_item jsonb;
    v_product record;
    v_product_request record;
    v_product_id bigint;
    v_variant text;
    v_quantity integer;
    v_price numeric;
    v_subtotal numeric;
    v_total numeric := 0;
    v_total_items integer := 0;
    v_order_items jsonb := '[]'::jsonb;
    v_order_number text;
    v_notification_token text;
    v_order_details text;
    v_has_non_primary_variants boolean;
BEGIN
    v_name := btrim(coalesce(p_customer_name, ''));
    v_address := btrim(coalesce(p_customer_address, ''));
    v_phone := regexp_replace(coalesce(p_customer_phone, ''), '\D', '', 'g');

    IF length(v_name) = 0 OR length(v_name) > 100 THEN
        RAISE EXCEPTION 'Invalid customer name';
    END IF;
    IF length(v_address) = 0 OR length(v_address) > 500 THEN
        RAISE EXCEPTION 'Invalid customer address';
    END IF;

    IF v_phone LIKE '0020%' THEN
        v_phone := substring(v_phone FROM 3);
    ELSIF v_phone LIKE '0%' THEN
        v_phone := '20' || substring(v_phone FROM 2);
    ELSIF length(v_phone) = 10 AND v_phone LIKE '1%' THEN
        v_phone := '20' || v_phone;
    END IF;
    IF v_phone !~ '^201[0125][0-9]{8}$' THEN
        RAISE EXCEPTION 'Invalid customer phone';
    END IF;

    IF p_items IS NULL OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid order items';
    END IF;
    IF jsonb_array_length(p_items) = 0 OR jsonb_array_length(p_items) > 50 THEN
        RAISE EXCEPTION 'Invalid order items';
    END IF;

    IF EXISTS (
        SELECT 1
          FROM jsonb_array_elements(p_items) AS entries(item)
         WHERE jsonb_typeof(item) <> 'object'
            OR coalesce(item ->> 'product_id', '') !~ '^[1-9][0-9]{0,17}$'
            OR coalesce(item ->> 'quantity', '') !~ '^[1-9][0-9]{0,2}$'
            OR length(btrim(coalesce(item ->> 'variant', ''))) = 0
            OR length(btrim(coalesce(item ->> 'variant', ''))) > 100
    ) THEN
        RAISE EXCEPTION 'Invalid order item';
    END IF;

    FOR v_item IN
        SELECT item
          FROM jsonb_array_elements(p_items) AS entries(item)
    LOOP
        v_product_id := (v_item ->> 'product_id')::bigint;
        v_variant := btrim(v_item ->> 'variant');

        SELECT p.id, p.title, p.price, p.variants
          INTO v_product
          FROM public.products AS p
         WHERE p.id = v_product_id;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Order contains an unknown product';
        END IF;

        v_has_non_primary_variants :=
            jsonb_typeof(v_product.variants) = 'array'
            AND EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(v_product.variants) AS variants(item)
                 WHERE regexp_replace(
                           regexp_replace(btrim(coalesce(item ->> 'name', '')), '[أإآ]', 'ا', 'g'),
                           '\s+', ' ', 'g'
                       ) <> 'النوع الاساسي'
            );

        IF v_has_non_primary_variants THEN
            IF NOT EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(v_product.variants) AS variants(item)
                 WHERE btrim(coalesce(item ->> 'name', '')) = v_variant
                   AND regexp_replace(
                           regexp_replace(btrim(coalesce(item ->> 'name', '')), '[أإآ]', 'ا', 'g'),
                           '\s+', ' ', 'g'
                       ) <> 'النوع الاساسي'
            ) THEN
                RAISE EXCEPTION 'Order contains an unknown product variant';
            END IF;
        ELSIF jsonb_typeof(v_product.variants) = 'array'
          AND jsonb_array_length(v_product.variants) > 0 THEN
            IF NOT EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(v_product.variants) AS variants(item)
                 WHERE btrim(coalesce(item ->> 'name', '')) = v_variant
                   AND regexp_replace(
                           regexp_replace(btrim(coalesce(item ->> 'name', '')), '[أإآ]', 'ا', 'g'),
                           '\s+', ' ', 'g'
                       ) = 'النوع الاساسي'
            ) THEN
                RAISE EXCEPTION 'Order contains an unknown product variant';
            END IF;
        ELSIF v_variant <> 'النوع الأساسي' THEN
            RAISE EXCEPTION 'Order contains an unknown product variant';
        END IF;
    END LOOP;

    FOR v_product_request IN
        SELECT (item ->> 'product_id')::bigint AS product_id,
               sum((item ->> 'quantity')::integer)::integer AS quantity
          FROM jsonb_array_elements(p_items) AS entries(item)
         GROUP BY (item ->> 'product_id')::bigint
         ORDER BY (item ->> 'product_id')::bigint
    LOOP
        SELECT p.id, p.stock_quantity
          INTO v_product
          FROM public.products AS p
         WHERE p.id = v_product_request.product_id
         FOR UPDATE;

        IF NOT FOUND
           OR v_product.stock_quantity IS NULL
           OR v_product.stock_quantity < v_product_request.quantity THEN
            RAISE EXCEPTION 'Insufficient stock or unknown product';
        END IF;

        UPDATE public.products
           SET stock_quantity = stock_quantity - v_product_request.quantity
         WHERE id = v_product_request.product_id;
    END LOOP;

    FOR v_item IN
        SELECT item
          FROM jsonb_array_elements(p_items) AS entries(item)
    LOOP
        v_product_id := (v_item ->> 'product_id')::bigint;
        v_variant := btrim(v_item ->> 'variant');
        v_quantity := (v_item ->> 'quantity')::integer;

        SELECT p.id, p.title, p.price, p.variants
          INTO v_product
          FROM public.products AS p
         WHERE p.id = v_product_id;

        IF v_product.title IS NULL OR v_product.price IS NULL OR v_product.price <= 0 THEN
            RAISE EXCEPTION 'Product price or name is invalid';
        END IF;

        v_has_non_primary_variants :=
            jsonb_typeof(v_product.variants) = 'array'
            AND EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(v_product.variants) AS variants(item)
                 WHERE regexp_replace(
                           regexp_replace(btrim(coalesce(item ->> 'name', '')), '[أإآ]', 'ا', 'g'),
                           '\s+', ' ', 'g'
                       ) <> 'النوع الاساسي'
            );

        IF v_has_non_primary_variants THEN
            IF NOT EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(v_product.variants) AS variants(item)
                 WHERE btrim(coalesce(item ->> 'name', '')) = v_variant
                   AND regexp_replace(
                           regexp_replace(btrim(coalesce(item ->> 'name', '')), '[أإآ]', 'ا', 'g'),
                           '\s+', ' ', 'g'
                       ) <> 'النوع الاساسي'
            ) THEN
                RAISE EXCEPTION 'Order contains an unknown product variant';
            END IF;
        ELSIF jsonb_typeof(v_product.variants) = 'array'
          AND jsonb_array_length(v_product.variants) > 0 THEN
            IF NOT EXISTS (
                SELECT 1
                  FROM jsonb_array_elements(v_product.variants) AS variants(item)
                 WHERE btrim(coalesce(item ->> 'name', '')) = v_variant
                   AND regexp_replace(
                           regexp_replace(btrim(coalesce(item ->> 'name', '')), '[أإآ]', 'ا', 'g'),
                           '\s+', ' ', 'g'
                       ) = 'النوع الاساسي'
            ) THEN
                RAISE EXCEPTION 'Order contains an unknown product variant';
            END IF;
        ELSIF v_variant <> 'النوع الأساسي' THEN
            RAISE EXCEPTION 'Order contains an unknown product variant';
        END IF;

        v_price := v_product.price::numeric;
        v_subtotal := v_price * v_quantity;
        v_total := v_total + v_subtotal;
        v_total_items := v_total_items + v_quantity;
        v_order_items := v_order_items || jsonb_build_array(
            jsonb_build_object(
                'product_id', v_product.id,
                'name', v_product.title,
                'variant', v_variant,
                'quantity', v_quantity,
                'unit_price', v_price,
                'subtotal', v_subtotal
            )
        );
    END LOOP;

    v_order_number := 'BKH-' ||
        floor(extract(epoch FROM clock_timestamp()) * 1000)::bigint::text ||
        '-' || upper(replace(gen_random_uuid()::text, '-', ''));
    v_notification_token := gen_random_uuid()::text;

    SELECT string_agg(
               format(
                   '- %s (%s) quantity: %s | subtotal: %s EGP',
                   item ->> 'name',
                   item ->> 'variant',
                   item ->> 'quantity',
                   item ->> 'subtotal'
               ),
               E'\n'
           )
      INTO v_order_details
      FROM jsonb_array_elements(v_order_items) AS entries(item);

    v_order_details := format('Order %s%s%s', v_order_number, E'\n', v_order_details);

    INSERT INTO public.orders (
        order_number,
        customer_name,
        customer_phone,
        customer_address,
        total_amount,
        items,
        order_details,
        total_items_count
    )
    VALUES (
        v_order_number,
        v_name,
        v_phone,
        v_address,
        v_total,
        v_order_items,
        v_order_details,
        v_total_items
    );

    INSERT INTO public.order_notification_tokens (order_number, token, expires_at)
    VALUES (v_order_number, v_notification_token, now() + interval '15 minutes');

    RETURN jsonb_build_object(
        'order_number', v_order_number,
        'notification_token', v_notification_token,
        'items', v_order_items,
        'total_amount', v_total,
        'total_items_count', v_total_items
    );
END;
$$;

REVOKE ALL ON FUNCTION public.create_order(text, text, text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_order(text, text, text, jsonb) TO anon, authenticated;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.orders FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.deduct_stock_for_order(text) FROM PUBLIC, anon, authenticated;
DROP FUNCTION IF EXISTS public.claim_whatsapp_notification(text, text);

CREATE OR REPLACE FUNCTION public.claim_whatsapp_notification(
    p_order_number text,
    p_notification_token text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_phone text;
    v_order_created_at timestamptz;
    v_token text;
    v_expires_at timestamptz;
    v_consumed_at timestamptz;
    v_claimed_order text;
BEGIN
    SELECT regexp_replace(o.customer_phone, '\D', '', 'g'),
           o.created_at,
           t.token,
           t.expires_at,
           t.consumed_at
      INTO v_phone, v_order_created_at, v_token, v_expires_at, v_consumed_at
      FROM public.orders AS o
      JOIN public.order_notification_tokens AS t USING (order_number)
     WHERE o.order_number = p_order_number
     FOR UPDATE OF t;

    IF NOT FOUND
       OR p_notification_token IS NULL
       OR v_token IS DISTINCT FROM p_notification_token
       OR v_consumed_at IS NOT NULL
       OR v_expires_at <= now()
       OR v_order_created_at < now() - interval '15 minutes'
       OR v_order_created_at > now() + interval '1 minute' THEN
        RETURN false;
    END IF;

    IF v_phone LIKE '0020%' THEN
        v_phone := substring(v_phone FROM 3);
    ELSIF v_phone LIKE '0%' THEN
        v_phone := '20' || substring(v_phone FROM 2);
    ELSIF length(v_phone) = 10 AND v_phone LIKE '1%' THEN
        v_phone := '20' || v_phone;
    END IF;

    IF v_phone !~ '^201[0125][0-9]{8}$' THEN
        RETURN false;
    END IF;

    PERFORM pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_phone, 0));

    IF EXISTS (
        SELECT 1
          FROM public.whatsapp_notification_dispatches
         WHERE phone = v_phone
           AND created_at > now() - interval '60 seconds'
    ) THEN
        RETURN false;
    END IF;

    INSERT INTO public.whatsapp_notification_dispatches (order_number, phone)
    VALUES (p_order_number, v_phone)
    ON CONFLICT DO NOTHING
    RETURNING order_number INTO v_claimed_order;

    IF v_claimed_order IS NULL THEN
        RETURN false;
    END IF;

    UPDATE public.order_notification_tokens
       SET consumed_at = now()
     WHERE order_number = p_order_number;

    RETURN true;
END;
$$;

REVOKE ALL ON FUNCTION public.claim_whatsapp_notification(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_whatsapp_notification(text, text) TO service_role;
