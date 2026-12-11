CREATE OR REPLACE FUNCTION public.prevent_self_role_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF public.current_user_id() = OLD.id AND NEW.role IS DISTINCT FROM OLD.role THEN
        RAISE EXCEPTION 'Users cannot change their own role';
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS profiles_prevent_self_role_change ON public.profiles;
CREATE TRIGGER profiles_prevent_self_role_change
    BEFORE UPDATE OF role ON public.profiles
    FOR EACH ROW
    EXECUTE FUNCTION public.prevent_self_role_change();
