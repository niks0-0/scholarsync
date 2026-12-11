-- Runtime config and badge tables used by the app.
CREATE TABLE IF NOT EXISTS public.app_settings (
    key TEXT PRIMARY KEY,
    value JSONB NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.app_settings (key, value)
VALUES ('require_email_verification', 'true'::JSONB)
ON CONFLICT (key) DO NOTHING;

ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE ON public.app_settings TO anon, authenticated;

DROP POLICY IF EXISTS app_settings_read_email_verification ON public.app_settings;
CREATE POLICY app_settings_read_email_verification ON public.app_settings
    FOR SELECT TO anon, authenticated
    USING (key = 'require_email_verification');

DROP POLICY IF EXISTS app_settings_admin_manage ON public.app_settings;
CREATE POLICY app_settings_admin_manage ON public.app_settings
    FOR ALL TO anon, authenticated
    USING (public.current_user_role() = 'admin')
    WITH CHECK (public.current_user_role() = 'admin');

CREATE TABLE IF NOT EXISTS public.badges (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    description TEXT NOT NULL DEFAULT '',
    tier TEXT NOT NULL DEFAULT 'bronze'
        CHECK (tier IN ('bronze', 'silver', 'gold', 'platinum', 'diamond', 'legend')),
    icon_name TEXT NOT NULL DEFAULT 'military_tech'
);

DO $$
DECLARE
    badge_id_type TEXT;
BEGIN
    SELECT format_type(a.atttypid, a.atttypmod)
    INTO badge_id_type
    FROM pg_attribute a
    WHERE a.attrelid = 'public.badges'::regclass
      AND a.attname = 'id'
      AND NOT a.attisdropped;

    EXECUTE format(
        'CREATE TABLE IF NOT EXISTS public.user_badges (
            id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
            user_id TEXT NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
            badge_id %s NOT NULL REFERENCES public.badges(id) ON DELETE CASCADE,
            date_earned TIMESTAMPTZ NOT NULL DEFAULT NOW(),
            UNIQUE (user_id, badge_id)
        )',
        badge_id_type
    );
END $$;

CREATE INDEX IF NOT EXISTS user_badges_user_id_idx
    ON public.user_badges(user_id);

ALTER TABLE public.badges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_badges ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.badges, public.user_badges TO anon, authenticated;

DROP POLICY IF EXISTS badges_read_all ON public.badges;
CREATE POLICY badges_read_all ON public.badges
    FOR SELECT TO anon, authenticated USING (TRUE);

DROP POLICY IF EXISTS user_badges_read_owner_or_admin ON public.user_badges;
CREATE POLICY user_badges_read_owner_or_admin ON public.user_badges
    FOR SELECT TO anon, authenticated
    USING (
        user_id = public.current_user_id()
        OR public.current_user_role() = 'admin'
    );
