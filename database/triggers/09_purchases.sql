-- =============================================================================
-- triggers/09_purchases.sql — Triggers de proveedores y compras: guardas de
-- estados terminales.
-- =============================================================================

CREATE TRIGGER trg_suppliers__set_updated_at
    BEFORE UPDATE ON purchases.suppliers
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_suppliers__set_updated_at ON purchases.suppliers IS
    'Mantiene suppliers.updated_at en cada modificación.';

CREATE TRIGGER trg_purchases__set_updated_at
    BEFORE UPDATE ON purchases.purchases
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_purchases__set_updated_at ON purchases.purchases IS
    'Mantiene purchases.updated_at (cambia al recibir o cancelar).';


-- Guarda de estados terminales: RECIBIDA y CANCELADA son finales e inmutables.
-- Una compra RECIBIDA ya generó stock y costo; corregirla monetariamente no
-- existe en v1 (las devoluciones a proveedor son futuras) y el stock se
-- corrige con AJUSTE.
CREATE FUNCTION purchases.enforce_purchase_terminal_states() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status IN ('RECIBIDA', 'CANCELADA') THEN
        RAISE EXCEPTION 'purchases: % es estado terminal e inmutable (el stock se corrige con AJUSTE)', OLD.status;
    END IF;
    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION purchases.enforce_purchase_terminal_states() IS
    'Trigger function guarda: una compra RECIBIDA o CANCELADA no se modifica jamás; solo PEDIDA admite ediciones y transiciones.';

CREATE TRIGGER trg_purchases__enforce_terminal_states
    BEFORE UPDATE ON purchases.purchases
    FOR EACH ROW EXECUTE FUNCTION purchases.enforce_purchase_terminal_states();
COMMENT ON TRIGGER trg_purchases__enforce_terminal_states ON purchases.purchases IS
    'RECIBIDA y CANCELADA son estados finales: la compra queda congelada.';

CREATE TRIGGER trg_purchases__forbid_delete
    BEFORE DELETE ON purchases.purchases
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_purchases__forbid_delete ON purchases.purchases IS
    'Las compras no se borran: CANCELADA conserva el registro.';


-- Guarda de las líneas: editables/borrables solo mientras la compra está
-- PEDIDA (receive sobrescribe cantidades ANTES de pasar a RECIBIDA, misma
-- transacción). El INSERT no se restringe aquí: una compra MAYORISTA nace
-- RECIBIDA con sus líneas en la misma transacción.
CREATE FUNCTION purchases.enforce_purchase_item_mutability() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    parent_status purchases.purchase_status;
BEGIN
    SELECT status INTO parent_status
    FROM purchases.purchases
    WHERE id = COALESCE(NEW.purchase_id, OLD.purchase_id);

    IF parent_status <> 'PEDIDA' THEN
        RAISE EXCEPTION 'purchase_items: las líneas solo se editan con la compra PEDIDA (estado actual: %)', parent_status;
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$;
COMMENT ON FUNCTION purchases.enforce_purchase_item_mutability() IS
    'Trigger function guarda: UPDATE/DELETE de líneas de compra solo mientras la compra está PEDIDA; una compra recibida congela su evidencia de costo.';

CREATE TRIGGER trg_purchase_items__enforce_mutability
    BEFORE UPDATE OR DELETE ON purchases.purchase_items
    FOR EACH ROW EXECUTE FUNCTION purchases.enforce_purchase_item_mutability();
COMMENT ON TRIGGER trg_purchase_items__enforce_mutability ON purchases.purchase_items IS
    'Las líneas de una compra recibida o cancelada son inmutables.';
