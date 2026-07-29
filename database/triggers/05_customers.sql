-- =============================================================================
-- triggers/05_customers.sql — Triggers de clientes.
-- =============================================================================

CREATE TRIGGER trg_customers__set_updated_at
    BEFORE UPDATE ON customers.customers
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_customers__set_updated_at ON customers.customers IS
    'Mantiene customers.updated_at en cada modificación.';

CREATE TRIGGER trg_customers__track_change
    AFTER INSERT OR UPDATE ON customers.customers
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_customers__track_change ON customers.customers IS
    'Publica altas y cambios de clientes en sync.changefeed; el POS los descarga para emitir comprobantes offline.';
