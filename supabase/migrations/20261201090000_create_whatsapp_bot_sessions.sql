CREATE TABLE public.whatsapp_sessions (
    session_id text PRIMARY KEY CHECK (session_id = 'primary'),
    encrypted_state text NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.whatsapp_sessions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.whatsapp_sessions FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.whatsapp_sessions TO service_role;
