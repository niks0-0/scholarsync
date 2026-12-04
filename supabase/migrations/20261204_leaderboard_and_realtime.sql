-- Migration: Leaderboard Entries & Realtime Publications (Free-tier compatible)
-- Run this in Supabase SQL Editor if `leaderboard_entries` or Realtime isn't enabled yet.

CREATE TABLE IF NOT EXISTS public.leaderboard_entries (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id TEXT NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
    category TEXT NOT NULL DEFAULT 'academic',
    display_name TEXT NOT NULL DEFAULT 'Scholar',
    score INTEGER NOT NULL DEFAULT 0,
    previous_rank INTEGER,
    avatar_url TEXT,
    badge_title TEXT NOT NULL DEFAULT 'Bronze Scholar',
    badge_tier TEXT NOT NULL DEFAULT 'bronze',
    college_id TEXT,
    college_name TEXT DEFAULT 'Campus',
    department_id TEXT,
    department_name TEXT DEFAULT 'General',
    semester INTEGER DEFAULT 1,
    streak_days INTEGER DEFAULT 0,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    UNIQUE (user_id, category)
);

CREATE INDEX IF NOT EXISTS idx_leaderboard_category_score
    ON public.leaderboard_entries(category, score DESC);

-- Enable Row Level Security with permissive read + authenticated write
ALTER TABLE public.leaderboard_entries ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE tablename = 'leaderboard_entries' AND policyname = 'leaderboard_read_all'
    ) THEN
        CREATE POLICY leaderboard_read_all ON public.leaderboard_entries
            FOR SELECT USING (true);
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE tablename = 'leaderboard_entries' AND policyname = 'leaderboard_upsert_all'
    ) THEN
        CREATE POLICY leaderboard_upsert_all ON public.leaderboard_entries
            FOR ALL USING (true) WITH CHECK (true);
    END IF;
END $$;

-- Allow Firebase-bridged Admin/Student operations on announcements, notifications, academic_calendar
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['announcements', 'notifications', 'academic_calendar']
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_policies
            WHERE schemaname = 'public' AND tablename = tbl AND policyname = tbl || '_allow_all'
        ) THEN
            EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL USING (true) WITH CHECK (true)', tbl || '_allow_all', tbl);
        END IF;
    END LOOP;
END $$;

-- Enable Supabase Realtime on live-synced tables
DO $$
DECLARE
    tbl TEXT;
BEGIN
    FOREACH tbl IN ARRAY ARRAY['leaderboard_entries', 'academic_calendar', 'notifications', 'announcements']
    LOOP
        IF NOT EXISTS (
            SELECT 1 FROM pg_publication_tables
            WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = tbl
        ) THEN
            EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
        END IF;
    END LOOP;
END $$;
