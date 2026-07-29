-- =============================================================================
-- triggers/06_sales.sql — Triggers de ventas: guardas de inmutabilidad.
-- La cabecera admite UNA sola transición (anular); items, pagos y documentos
-- son tablas-libro estrictas.
-- =============================================================================

CREATE TRIGGER trg_sales__set_updated_at
    BEFORE UPDATE ON sales.sales
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_sales__set_updated_at ON sales.sales IS
    'Mantiene sales.updated_at (una venta solo se modifica al anularse).';


-- Guarda de la única transición permitida: COMPLETADA → ANULADA con TODOS los
-- datos de la venta congelados (dinero, identidad, fechas). Cualquier otra
-- edición — incluso desde un bug del propio server — aborta.
CREATE FUNCTION sales.enforce_sale_void() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status = 'ANULADA' THEN
        RAISE EXCEPTION 'sales.sales: una venta ANULADA es inmutable';
    END IF;
    IF NEW.status <> 'ANULADA' THEN
        RAISE EXCEPTION 'sales.sales: única modificación permitida = anular (COMPLETADA → ANULADA)';
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.branch_id IS DISTINCT FROM OLD.branch_id
        OR NEW.terminal_id IS DISTINCT FROM OLD.terminal_id
        OR NEW.cash_session_id IS DISTINCT FROM OLD.cash_session_id
        OR NEW.user_id IS DISTINCT FROM OLD.user_id
        OR NEW.customer_id IS DISTINCT FROM OLD.customer_id
        OR NEW.local_number IS DISTINCT FROM OLD.local_number
        OR NEW.sold_at IS DISTINCT FROM OLD.sold_at
        OR NEW.sold_on_local IS DISTINCT FROM OLD.sold_on_local
        OR NEW.subtotal_cents IS DISTINCT FROM OLD.subtotal_cents
        OR NEW.discount_cents IS DISTINCT FROM OLD.discount_cents
        OR NEW.discount_authorized_by IS DISTINCT FROM OLD.discount_authorized_by
        OR NEW.icbper_cents IS DISTINCT FROM OLD.icbper_cents
        OR NEW.total_cents IS DISTINCT FROM OLD.total_cents
        OR NEW.cash_rounding_cents IS DISTINCT FROM OLD.cash_rounding_cents
        OR NEW.tax_cents IS DISTINCT FROM OLD.tax_cents
        OR NEW.received_at IS DISTINCT FROM OLD.received_at
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
        RAISE EXCEPTION 'sales.sales: anular no modifica los datos de la venta (solo status, voided_at, voided_by y void_reason)';
    END IF;
    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION sales.enforce_sale_void() IS
    'Trigger function guarda: en sales.sales solo permite la transición COMPLETADA → ANULADA y verifica columna por columna que el resto de la venta quede congelado.';

CREATE TRIGGER trg_sales__enforce_void
    BEFORE UPDATE ON sales.sales
    FOR EACH ROW EXECUTE FUNCTION sales.enforce_sale_void();
COMMENT ON TRIGGER trg_sales__enforce_void ON sales.sales IS
    'Única transición permitida en ventas: anular; el dinero y la identidad quedan congelados.';

CREATE TRIGGER trg_sales__forbid_delete
    BEFORE DELETE ON sales.sales
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_sales__forbid_delete ON sales.sales IS
    'Las ventas jamás se borran: anular conserva todo el registro.';

CREATE TRIGGER trg_sale_items__forbid_change
    BEFORE UPDATE OR DELETE ON sales.sale_items
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_sale_items__forbid_change ON sales.sale_items IS
    'Las líneas de venta son libro mayor: inmutables.';

CREATE TRIGGER trg_payments__forbid_change
    BEFORE UPDATE OR DELETE ON sales.payments
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_payments__forbid_change ON sales.payments IS
    'Los pagos son libro mayor: inmutables.';

CREATE TRIGGER trg_sale_documents__forbid_change
    BEFORE UPDATE OR DELETE ON sales.sale_documents
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_sale_documents__forbid_change ON sales.sale_documents IS
    'Un comprobante emitido jamás se reescribe; el ciclo fiscal de F3 agrega documentos nuevos (NC), no ediciones.';
