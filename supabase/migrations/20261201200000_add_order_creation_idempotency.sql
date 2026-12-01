ALTER FUNCTION public.create_order(text, text, text, jsonb)
    RENAME TO create_order_without_idempotency;

REVOKE ALL ON FUNCTION public.create_order_without_idempotency(text, text, text, jsonb)
    FROM PUBLIC, anon, authenticated;

CREATE TABLE public.order_creation_idempotency (
    idempotency_key uuid PRIMARY KEY,
    order_number text UNIQUE
        REFERENCES public.orders (order_number) ON DELETE CASCADE,
    created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.order_creation_idempotency ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.order_creation_idempotency FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.order_creation_idempotency TO service_role;

CREATE OR REPLACE FUNCTION public.create_order(
    p_customer_name text,
    p_customer_phone text,
    p_customer_address text,
    p_items jsonb,
    p_idempotency_key uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_idempotency_key uuid := coalesce(p_idempotency_key, gen_random_uuid());
    v_claimed_key uuid;
    v_name text;
    v_phone text;
    v_address text;
    v_request_items jsonb;
    v_existing_order_number text;
    v_existing_name text;
    v_existing_phone text;
    v_existing_address text;
    v_existing_order_items jsonb;
    v_existing_request_items jsonb;
    v_existing_total numeric;
    v_existing_total_items integer;
    v_existing_token text;
    v_result jsonb;
    v_order_number text;
BEGIN
    v_name := btrim(coalesce(p_customer_name, ''));
    v_address := btrim(coalesce(p_customer_address, ''));
    v_phone := regexp_replace(coalesce(p_customer_phone, ''), '\D', '', 'g');

    IF v_phone LIKE '0020%' THEN
        v_phone := substring(v_phone FROM 3);
    ELSIF v_phone LIKE '0%' THEN
        v_phone := '20' || substring(v_phone FROM 2);
    ELSIF length(v_phone) = 10 AND v_phone LIKE '1%' THEN
        v_phone := '20' || v_phone;
    END IF;

    IF p_items IS NULL OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN
        RAISE EXCEPTION 'Invalid order items';
    END IF;
    IF jsonb_array_length(p_items) = 0 OR jsonb_array_length(p_items) > 50 THEN
        RAISE EXCEPTION 'Invalid order items';
    END IF;

    SELECT coalesce(
               jsonb_agg(
                   jsonb_build_object(
                       'product_id', item ->> 'product_id',
                       'variant', btrim(coalesce(item ->> 'variant', '')),
                       'quantity', item ->> 'quantity'
                   )
                   ORDER BY
                       item ->> 'product_id',
                       btrim(coalesce(item ->> 'variant', '')),
                       item ->> 'quantity'
               ),
               '[]'::jsonb
           )
      INTO v_request_items
      FROM jsonb_array_elements(p_items) AS entries(item);

    INSERT INTO public.order_creation_idempotency (idempotency_key)
    VALUES (v_idempotency_key)
    ON CONFLICT (idempotency_key) DO NOTHING
    RETURNING idempotency_key INTO v_claimed_key;

    IF v_claimed_key IS NULL THEN
        SELECT idempotency.order_number
          INTO v_existing_order_number
          FROM public.order_creation_idempotency AS idempotency
         WHERE idempotency.idempotency_key = v_idempotency_key;

        IF NOT FOUND OR v_existing_order_number IS NULL THEN
            RAISE EXCEPTION 'Unable to resolve the existing idempotent order';
        END IF;

        SELECT order_row.customer_name,
               order_row.customer_phone,
               order_row.customer_address,
               order_row.items,
               order_row.total_amount,
               order_row.total_items_count,
               token_row.token
          INTO v_existing_name,
               v_existing_phone,
               v_existing_address,
               v_existing_order_items,
               v_existing_total,
               v_existing_total_items,
               v_existing_token
          FROM public.orders AS order_row
          JOIN public.order_notification_tokens AS token_row
            ON token_row.order_number = order_row.order_number
         WHERE order_row.order_number = v_existing_order_number;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'Unable to resolve the existing idempotent order';
        END IF;

        SELECT coalesce(
                   jsonb_agg(
                       jsonb_build_object(
                           'product_id', item ->> 'product_id',
                           'variant', btrim(coalesce(item ->> 'variant', '')),
                           'quantity', item ->> 'quantity'
                       )
                       ORDER BY
                           item ->> 'product_id',
                           btrim(coalesce(item ->> 'variant', '')),
                           item ->> 'quantity'
                   ),
                   '[]'::jsonb
               )
          INTO v_existing_request_items
          FROM jsonb_array_elements(coalesce(v_existing_order_items, '[]'::jsonb))
               AS entries(item);

        IF v_existing_name IS DISTINCT FROM v_name
           OR v_existing_phone IS DISTINCT FROM v_phone
           OR v_existing_address IS DISTINCT FROM v_address
           OR v_existing_request_items IS DISTINCT FROM v_request_items THEN
            RAISE EXCEPTION 'Idempotency key was already used for a different order';
        END IF;

        RETURN jsonb_build_object(
            'order_number', v_existing_order_number,
            'notification_token', v_existing_token,
            'items', v_existing_order_items,
            'total_amount', v_existing_total,
            'total_items_count', v_existing_total_items
        );
    END IF;

    v_result := public.create_order_without_idempotency(
        p_customer_name,
        p_customer_phone,
        p_customer_address,
        p_items
    );
    v_order_number := v_result ->> 'order_number';

    IF v_order_number IS NULL THEN
        RAISE EXCEPTION 'Unable to save the idempotent order result';
    END IF;

    UPDATE public.order_creation_idempotency
       SET order_number = v_order_number
     WHERE idempotency_key = v_idempotency_key;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Unable to save the idempotent order result';
    END IF;

    RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.create_order(text, text, text, jsonb, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.create_order(text, text, text, jsonb, uuid) TO anon, authenticated;

NOTIFY pgrst, 'reload schema';
