-- =============================================================================
-- triggers/01_organization.sql — Triggers de configuración y organización.
-- Reglas generales (aplican a toda la carpeta triggers/):
--   · trg_*__set_updated_at : toda tabla mutable (con columna updated_at).
--   · trg_*__track_change   : toda tabla publicada al POS por pull (registra
--     la fila en sync.changefeed con seq en orden de commit). Las tablas RBAC
--     (roles, permissions, role_permissions, user_roles) no lo llevan: viajan
--     como snapshot completo en cada pull; user_roles "toca" al usuario.
--   · trg_*__forbid_change  : tablas-libro append-only (UPDATE/DELETE abortan).
--     Las transiciones permitidas (p. ej. anular una venta) tienen su guarda
--     propia columna por columna en el archivo de su dominio.
--   · Solo infraestructura e integridad; la lógica de negocio vive en Go.
-- =============================================================================

CREATE TRIGGER trg_business_settings__set_updated_at
    BEFORE UPDATE ON org.business_settings
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_business_settings__set_updated_at ON org.business_settings IS
    'Mantiene business_settings.updated_at en cada modificación.';

CREATE TRIGGER trg_business_settings__track_change
    AFTER INSERT OR UPDATE ON org.business_settings
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_business_settings__track_change ON org.business_settings IS
    'Publica los cambios de configuración (nombre, pie de ticket) en sync.changefeed; llegan al POS en el siguiente pull.';

CREATE TRIGGER trg_warehouses__set_updated_at
    BEFORE UPDATE ON org.warehouses
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_warehouses__set_updated_at ON org.warehouses IS
    'Mantiene warehouses.updated_at en cada modificación.';

CREATE TRIGGER trg_warehouses__track_change
    AFTER INSERT OR UPDATE ON org.warehouses
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_warehouses__track_change ON org.warehouses IS
    'Publica altas y cambios de almacenes en sync.changefeed; el POS conoce el almacén de su sucursal vía pull.';

CREATE TRIGGER trg_branches__set_updated_at
    BEFORE UPDATE ON org.branches
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_branches__set_updated_at ON org.branches IS
    'Mantiene branches.updated_at en cada modificación.';

CREATE TRIGGER trg_branches__track_change
    AFTER INSERT OR UPDATE ON org.branches
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_branches__track_change ON org.branches IS
    'Publica altas y cambios de sucursales en sync.changefeed para el pull de las terminales.';


-- Guarda de integridad: el almacén de una sucursal es inmutable.
-- Reasignarlo dejaría a las terminales de la sucursal convergiendo contra el
-- stock de OTRO almacén sin transición posible (local_stock quedaría mezclado).
-- El cambio real de almacén de una tienda = sucursal nueva + desactivar la vieja.
CREATE FUNCTION org.forbid_branch_warehouse_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.warehouse_id IS DISTINCT FROM OLD.warehouse_id THEN
        RAISE EXCEPTION 'branches.warehouse_id es inmutable: el almacén se fija al crear la sucursal; para cambiar de almacén se crea una sucursal nueva';
    END IF;
    RETURN NEW;
END;
$$;
COMMENT ON FUNCTION org.forbid_branch_warehouse_change() IS
    'Trigger function guarda: aborta cualquier UPDATE que intente reasignar branches.warehouse_id (rompería la convergencia de stock de las terminales de la sucursal).';

CREATE TRIGGER trg_branches__forbid_warehouse_change
    BEFORE UPDATE ON org.branches
    FOR EACH ROW EXECUTE FUNCTION org.forbid_branch_warehouse_change();
COMMENT ON TRIGGER trg_branches__forbid_warehouse_change ON org.branches IS
    'Hace inmutable branches.warehouse_id después de la creación.';
