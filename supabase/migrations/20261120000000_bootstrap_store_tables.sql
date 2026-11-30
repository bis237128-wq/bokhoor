CREATE TABLE IF NOT EXISTS public.products (
    id bigint PRIMARY KEY,
    title text NOT NULL,
    price numeric NOT NULL CHECK (price > 0),
    stock_quantity integer NOT NULL DEFAULT 0 CHECK (stock_quantity >= 0),
    badge text,
    variants jsonb NOT NULL DEFAULT '[]'::jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.reviews (
    id bigint PRIMARY KEY,
    img text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.orders (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_name text NOT NULL,
    customer_phone text NOT NULL,
    customer_address text NOT NULL,
    total_amount numeric NOT NULL CHECK (total_amount >= 0),
    order_details text,
    total_items_count integer NOT NULL DEFAULT 0 CHECK (total_items_count >= 0),
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.analytics (
    ip text PRIMARY KEY,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.shares (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    action_type text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.analytics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shares ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.is_store_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = ''
AS $$
    SELECT COALESCE(auth.jwt() -> 'app_metadata' ->> 'store_admin', 'false') = 'true';
$$;

GRANT EXECUTE ON FUNCTION public.is_store_admin() TO anon, authenticated;

DROP POLICY IF EXISTS products_public_read ON public.products;
CREATE POLICY products_public_read
    ON public.products FOR SELECT TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS reviews_public_read ON public.reviews;
CREATE POLICY reviews_public_read
    ON public.reviews FOR SELECT TO anon, authenticated
    USING (true);

DROP POLICY IF EXISTS analytics_anon_insert ON public.analytics;
CREATE POLICY analytics_anon_insert
    ON public.analytics FOR INSERT TO anon, authenticated
    WITH CHECK (true);

DROP POLICY IF EXISTS shares_anon_insert ON public.shares;
CREATE POLICY shares_anon_insert
    ON public.shares FOR INSERT TO anon, authenticated
    WITH CHECK (true);

DROP POLICY IF EXISTS analytics_admin_read ON public.analytics;
CREATE POLICY analytics_admin_read
    ON public.analytics FOR SELECT TO authenticated
    USING (public.is_store_admin());

DROP POLICY IF EXISTS shares_admin_read ON public.shares;
CREATE POLICY shares_admin_read
    ON public.shares FOR SELECT TO authenticated
    USING (public.is_store_admin());

REVOKE ALL ON public.orders FROM PUBLIC, anon, authenticated;
