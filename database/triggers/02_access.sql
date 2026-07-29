-- =============================================================================
-- triggers/02_access.sql — Triggers de identidad y acceso.
-- =============================================================================

CREATE TRIGGER trg_users__set_updated_at
    BEFORE UPDATE ON access.users
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_users__set_updated_at ON access.users IS
    'Mantiene users.updated_at en cada modificación.';

CREATE TRIGGER trg_users__track_change
    AFTER INSERT OR UPDATE ON access.users
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_users__track_change ON access.users IS
    'Publica altas, bajas y cambios de PIN de usuarios en sync.changefeed; crítico para que lleguen al POS.';

CREATE TRIGGER trg_roles__set_updated_at
    BEFORE UPDATE ON access.roles
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_roles__set_updated_at ON access.roles IS
    'Mantiene roles.updated_at en cada modificación.';

CREATE TRIGGER trg_user_roles__touch_user
    AFTER INSERT OR UPDATE OR DELETE ON access.user_roles
    FOR EACH ROW EXECUTE FUNCTION sync.touch_user();
COMMENT ON TRIGGER trg_user_roles__touch_user ON access.user_roles IS
    'Republica la fila del usuario en sync.changefeed cuando cambian sus roles: el POS recibe al usuario junto con el snapshot RBAC nuevo en el mismo pull.';

CREATE TRIGGER trg_audit_events__forbid_change
    BEFORE UPDATE OR DELETE ON access.audit_events
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_audit_events__forbid_change ON access.audit_events IS
    'La auditoría es append-only: nadie edita ni borra el rastro de acciones privilegiadas.';
