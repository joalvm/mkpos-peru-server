-- =============================================================================
-- triggers/07_inventory.sql — Triggers de inventario: proyección de stock y
-- guardas de inmutabilidad del kardex y los conteos.
-- =============================================================================

CREATE TRIGGER trg_stock_movements__forbid_change
    BEFORE UPDATE OR DELETE ON inventory.stock_movements
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_stock_movements__forbid_change ON inventory.stock_movements IS
    'El kardex es libro mayor: inmutable. Corregir = insertar un AJUSTE (con corrects_movement_id si revierte un movimiento puntual).';

CREATE TRIGGER trg_stock_movements__apply
    AFTER INSERT ON inventory.stock_movements
    FOR EACH ROW EXECUTE FUNCTION inventory.apply_stock_movement();
COMMENT ON TRIGGER trg_stock_movements__apply ON inventory.stock_movements IS
    'Proyecta cada movimiento sobre inventory.warehouse_stock (saldo += quantity); único escritor de la proyección.';

-- Guarda del único escritor: la proyección solo la escribe el trigger del
-- kardex (apply_stock_movement). pg_trigger_depth() ≥ 2 significa "esta
-- escritura viene desde dentro de otro trigger"; una sesión que haga
-- INSERT/UPDATE/DELETE directo llega con profundidad 1 y se rechaza.
CREATE FUNCTION inventory.enforce_projection_writer() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF pg_trigger_depth() < 2 THEN
        RAISE EXCEPTION 'warehouse_stock es una proyección del kardex: se escribe solo vía stock_movements (trigger apply_stock_movement), jamás a mano';
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$;
COMMENT ON FUNCTION inventory.enforce_projection_writer() IS
    'Trigger function guarda: rechaza toda escritura directa sobre warehouse_stock; solo el trigger del kardex (profundidad de triggers ≥ 2) puede escribir la proyección.';

CREATE TRIGGER trg_warehouse_stock__enforce_writer
    BEFORE INSERT OR UPDATE OR DELETE ON inventory.warehouse_stock
    FOR EACH ROW EXECUTE FUNCTION inventory.enforce_projection_writer();
COMMENT ON TRIGGER trg_warehouse_stock__enforce_writer ON inventory.warehouse_stock IS
    'Único escritor: la proyección de stock no se edita a mano; todo pasa por stock_movements.';

CREATE TRIGGER trg_warehouse_stock__set_updated_at
    BEFORE UPDATE ON inventory.warehouse_stock
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_warehouse_stock__set_updated_at ON inventory.warehouse_stock IS
    'Mantiene warehouse_stock.updated_at en cada actualización de la proyección.';

CREATE TRIGGER trg_warehouse_stock__track_change
    AFTER INSERT OR UPDATE ON inventory.warehouse_stock
    FOR EACH ROW EXECUTE FUNCTION sync.track_warehouse_stock();
COMMENT ON TRIGGER trg_warehouse_stock__track_change ON inventory.warehouse_stock IS
    'Publica el saldo (almacén, producto) en sync.changefeed; el POS aplica el stock de su almacén a local_stock solo con outbox drenado.';

CREATE TRIGGER trg_inventory_counts__set_updated_at
    BEFORE UPDATE ON inventory.inventory_counts
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_inventory_counts__set_updated_at ON inventory.inventory_counts IS
    'Mantiene inventory_counts.updated_at (cambia al aplicar o cancelar el conteo).';


-- Guarda del ciclo de vida del conteo: tras APLICADO/CANCELADO la cabecera es
-- inmutable; mientras está EN_CURSO, su identidad (almacén, creador) tampoco
-- se reescribe.
CREATE FUNCTION inventory.enforce_count_transition() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.status IN ('APLICADO', 'CANCELADO') THEN
        RAISE EXCEPTION 'inventory_counts: un conteo % es inmutable (la evidencia de un AJUSTE emitido no se reescribe)', OLD.status;
    END IF;
    IF NEW.id IS DISTINCT FROM OLD.id
        OR NEW.warehouse_id IS DISTINCT FROM OLD.warehouse_id
        OR NEW.created_by IS DISTINCT FROM OLD.created_by
        OR NEW.created_at IS DISTINCT FROM OLD.created_at
    THEN
        RAISE EXCEPTION 'inventory_counts: id, warehouse_id, created_by y created_at son inmutables';
    END IF;
    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION inventory.enforce_count_transition() IS
    'Trigger function guarda: los conteos APLICADO/CANCELADO son inmutables y la identidad del conteo no se reescribe mientras está EN_CURSO.';

CREATE TRIGGER trg_inventory_counts__enforce_transition
    BEFORE UPDATE ON inventory.inventory_counts
    FOR EACH ROW EXECUTE FUNCTION inventory.enforce_count_transition();
COMMENT ON TRIGGER trg_inventory_counts__enforce_transition ON inventory.inventory_counts IS
    'Impide reabrir o editar conteos aplicados/cancelados.';

CREATE TRIGGER trg_inventory_counts__forbid_delete
    BEFORE DELETE ON inventory.inventory_counts
    FOR EACH ROW EXECUTE FUNCTION public.forbid_change();
COMMENT ON TRIGGER trg_inventory_counts__forbid_delete ON inventory.inventory_counts IS
    'Los conteos no se borran: cancelar conserva el registro.';


-- Guarda de las líneas del conteo: solo se insertan, editan o borran mientras
-- el conteo padre está EN_CURSO. El apply recalcula expected_qty ANTES de
-- pasar el conteo a APLICADO (misma transacción), así que esta guarda no lo
-- estorba; después congela la evidencia.
CREATE FUNCTION inventory.enforce_count_item_mutability() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    parent_status inventory.inventory_count_status;
BEGIN
    SELECT status INTO parent_status
    FROM inventory.inventory_counts
    WHERE id = COALESCE(NEW.inventory_count_id, OLD.inventory_count_id);

    IF parent_status IS DISTINCT FROM 'EN_CURSO' THEN
        RAISE EXCEPTION 'inventory_count_items: las líneas solo se modifican con el conteo EN_CURSO (estado actual: %)', parent_status;
    END IF;
    RETURN COALESCE(NEW, OLD);
END;
$$;
COMMENT ON FUNCTION inventory.enforce_count_item_mutability() IS
    'Trigger function guarda: INSERT/UPDATE/DELETE de líneas de conteo solo mientras el conteo padre está EN_CURSO; tras aplicar o cancelar, la evidencia queda congelada.';

CREATE TRIGGER trg_inventory_count_items__enforce_mutability
    BEFORE INSERT OR UPDATE OR DELETE ON inventory.inventory_count_items
    FOR EACH ROW EXECUTE FUNCTION inventory.enforce_count_item_mutability();
COMMENT ON TRIGGER trg_inventory_count_items__enforce_mutability ON inventory.inventory_count_items IS
    'Las líneas de un conteo aplicado o cancelado son inmutables.';
