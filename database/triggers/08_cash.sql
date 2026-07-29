-- =============================================================================
-- triggers/08_cash.sql — Triggers de caja: guardas de inmutabilidad.
-- =============================================================================

CREATE TRIGGER trg_cash_sessions__set_updated_at
    BEFORE UPDATE ON cash.cash_sessions
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_cash_sessions__set_updated_at ON cash.cash_sessions IS
    'Mantiene cash_sessions.updated_at (cambia al cerrar la sesión).';


-- Guarda del ciclo de vida de la sesión: una sesión CERRADA es inmutable y la
-- apertura (identidad, monto inicial) jamás se reescribe. La única
-- modificación legítima es el cierre (llenar los 5 campos de arqueo juntos —
-- el CHECK de la tabla ya lo exige).
CREATE FUNCTION cash.enforce_cash_session_close() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.closed_at IS NOT NULL THEN
        RAISE EXCEPTION 'cash_sessions: una sesión cerrada es inmutable (el arqueo es un hecho)';
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
        OR NEW.terminal_id IS DISTINCT FROM OLD.terminal_id
        OR NEW.opened_by IS DISTINCT FROM OLD.opened_by
        OR NEW.opened_at IS DISTINCT FROM OLD.opened_at
        OR NEW.opening_cents IS DISTINCT FROM OLD.opening_cents
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
        RAISE EXCEPTION 'cash_sessions: la apertura no se reescribe (solo se permite cerrar la sesión)';
    END IF;
    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION cash.enforce_cash_session_close() IS
    'Trigger function guarda: en cash_sessions solo permite el cierre; sesión cerrada = inmutable, apertura congelada.';

CREATE TRIGGER trg_cash_sessions__enforce_close
    BEFORE UPDATE ON cash.cash_sessions
    FOR EACH ROW EXECUTE FUNCTION cash.enforce_cash_session_close();
COMMENT ON TRIGGER trg_cash_sessions__enforce_close ON cash.cash_sessions IS
    'Única modificación permitida: cerrar la sesión; después es inmutable.';

CREATE TRIGGER trg_cash_sessions__forbid_delete
    BEFORE DELETE ON cash.cash_sessions
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_cash_sessions__forbid_delete ON cash.cash_sessions IS
    'Las sesiones de caja no se borran jamás.';

CREATE TRIGGER trg_cash_movements__forbid_change
    BEFORE UPDATE OR DELETE ON cash.cash_movements
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_cash_movements__forbid_change ON cash.cash_movements IS
    'Los movimientos de caja son libro mayor: inmutables. Corregir = movimiento contrario con reverses_cash_movement_id.';
