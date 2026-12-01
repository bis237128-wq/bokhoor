ALTER TABLE public.whatsapp_notification_dispatches
    ADD COLUMN IF NOT EXISTS failure_reason text,
    ADD COLUMN IF NOT EXISTS email_alert_status text
        CHECK (email_alert_status IN ('sent', 'failed', 'not_configured', 'not_applicable')),
    ADD COLUMN IF NOT EXISTS email_alert_attempted_at timestamptz;

CREATE INDEX IF NOT EXISTS whatsapp_notification_dispatches_created_at_idx
    ON public.whatsapp_notification_dispatches (created_at DESC);

REVOKE ALL ON public.orders FROM PUBLIC, anon;
GRANT SELECT ON public.orders TO authenticated;

DROP POLICY IF EXISTS orders_store_admin_read ON public.orders;
CREATE POLICY orders_store_admin_read
    ON public.orders FOR SELECT TO authenticated
    USING (public.is_store_admin());

GRANT SELECT ON public.products TO anon, authenticated;
GRANT SELECT ON public.analytics, public.shares TO authenticated;
GRANT SELECT ON public.whatsapp_notification_dispatches TO authenticated;

DROP POLICY IF EXISTS whatsapp_dispatches_store_admin_read
    ON public.whatsapp_notification_dispatches;
CREATE POLICY whatsapp_dispatches_store_admin_read
    ON public.whatsapp_notification_dispatches FOR SELECT TO authenticated
    USING (public.is_store_admin());

CREATE TABLE public.stock_adjustments (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    product_id bigint REFERENCES public.products (id) ON DELETE SET NULL,
    product_title text NOT NULL,
    previous_quantity integer NOT NULL CHECK (previous_quantity >= 0),
    new_quantity integer NOT NULL CHECK (new_quantity >= 0),
    delta integer NOT NULL,
    reason text NOT NULL,
    actor_id uuid,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX stock_adjustments_created_at_idx
    ON public.stock_adjustments (created_at DESC);

ALTER TABLE public.stock_adjustments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.stock_adjustments FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.stock_adjustments TO authenticated;

CREATE POLICY stock_adjustments_store_admin_read
    ON public.stock_adjustments FOR SELECT TO authenticated
    USING (public.is_store_admin());

CREATE OR REPLACE FUNCTION public.touch_product_updated_at()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = pg_catalog
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS products_touch_updated_at ON public.products;
CREATE TRIGGER products_touch_updated_at
    BEFORE UPDATE ON public.products
    FOR EACH ROW
    EXECUTE FUNCTION public.touch_product_updated_at();

CREATE OR REPLACE FUNCTION public.log_product_stock_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_reason text;
BEGIN
    IF NEW.stock_quantity IS NOT DISTINCT FROM OLD.stock_quantity THEN
        RETURN NEW;
    END IF;

    v_reason := NULLIF(current_setting('app.stock_adjustment_reason', true), '');

    INSERT INTO public.stock_adjustments (
        product_id,
        product_title,
        previous_quantity,
        new_quantity,
        delta,
        reason,
        actor_id
    )
    VALUES (
        NEW.id,
        NEW.title,
        OLD.stock_quantity,
        NEW.stock_quantity,
        NEW.stock_quantity - OLD.stock_quantity,
        coalesce(v_reason, 'Stock quantity changed'),
        auth.uid()
    );

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS products_log_stock_change ON public.products;
CREATE TRIGGER products_log_stock_change
    AFTER UPDATE OF stock_quantity ON public.products
    FOR EACH ROW
    EXECUTE FUNCTION public.log_product_stock_change();

CREATE OR REPLACE FUNCTION public.admin_adjust_stock(
    p_product_id bigint,
    p_mode text,
    p_quantity integer,
    p_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE
    v_product public.products%ROWTYPE;
    v_new_quantity bigint;
    v_reason text;
BEGIN
    IF NOT coalesce(public.is_store_admin(), false) THEN
        RAISE EXCEPTION 'Admin access required' USING ERRCODE = '42501';
    END IF;
    IF p_product_id IS NULL OR p_product_id <= 0
       OR p_mode IS NULL OR p_mode NOT IN ('set', 'delta')
       OR p_quantity IS NULL THEN
        RAISE EXCEPTION 'Invalid stock adjustment';
    END IF;
    IF p_mode = 'delta' AND p_quantity = 0 THEN
        RAISE EXCEPTION 'Stock adjustment delta cannot be zero';
    END IF;
    IF p_mode = 'set' AND p_quantity < 0 THEN
        RAISE EXCEPTION 'Stock quantity cannot be negative';
    END IF;
    IF p_reason IS NOT NULL AND length(btrim(p_reason)) > 250 THEN
        RAISE EXCEPTION 'Stock adjustment reason is too long';
    END IF;

    SELECT *
      INTO v_product
      FROM public.products
     WHERE id = p_product_id
     FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Product not found';
    END IF;

    v_new_quantity := CASE
        WHEN p_mode = 'set' THEN p_quantity::bigint
        ELSE v_product.stock_quantity::bigint + p_quantity::bigint
    END;
    IF v_new_quantity < 0 OR v_new_quantity > 2147483647 THEN
        RAISE EXCEPTION 'Resulting stock quantity is out of range';
    END IF;

    v_reason := coalesce(nullif(btrim(p_reason), ''), 'Dashboard stock adjustment');
    PERFORM set_config('app.stock_adjustment_reason', v_reason, true);

    UPDATE public.products
       SET stock_quantity = v_new_quantity::integer
     WHERE id = p_product_id;

    RETURN jsonb_build_object(
        'product_id', p_product_id,
        'product_title', v_product.title,
        'previous_quantity', v_product.stock_quantity,
        'new_quantity', v_new_quantity,
        'delta', v_new_quantity - v_product.stock_quantity,
        'reason', v_reason
    );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_adjust_stock(bigint, text, integer, text)
    FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_adjust_stock(bigint, text, integer, text)
    TO authenticated;

NOTIFY pgrst, 'reload schema';
