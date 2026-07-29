-- =============================================================================
-- views.sql — Vistas derivadas.
-- El stock NUNCA se guarda como saldo editable: se deriva del libro mayor
-- stock_movements. La lectura operativa usa la proyección
-- inventory.warehouse_stock (mantenida por trigger, publicada por el
-- changefeed); esta vista es la verificación cruzada contra el ledger.
-- =============================================================================

-- Stock por producto y almacén recalculado desde cero (SUM del ledger), en
-- unidad base entera del producto. Uso: auditoría y tests de consistencia
-- (stock_levels debe coincidir SIEMPRE con warehouse_stock; si difieren, hay
-- un bug en la proyección). No se consulta en rutas calientes.
CREATE VIEW inventory.stock_levels AS
SELECT
    sm.warehouse_id,
    sm.product_id,
    SUM(sm.quantity)::bigint AS quantity,
    MAX(sm.occurred_at)      AS last_movement_at
FROM inventory.stock_movements sm
GROUP BY sm.warehouse_id, sm.product_id;

COMMENT ON VIEW inventory.stock_levels IS
    'Verificación cruzada del inventario: stock por producto y almacén derivado como SUM(quantity) del libro mayor stock_movements. Debe coincidir siempre con la proyección inventory.warehouse_stock (la que leen la API y el sync); cualquier diferencia es un bug de la proyección. El stock por sucursal se obtiene uniendo branches.warehouse_id (sucursales que comparten almacén ven el mismo saldo).';
COMMENT ON COLUMN inventory.stock_levels.warehouse_id IS 'Almacén del saldo.';
COMMENT ON COLUMN inventory.stock_levels.product_id IS 'Producto del saldo.';
COMMENT ON COLUMN inventory.stock_levels.quantity IS 'Existencia recalculada en unidad base ENTERA del producto; puede ser negativa si hubo ventas sin registrar compras (se corrige con AJUSTE tras conteo físico).';
COMMENT ON COLUMN inventory.stock_levels.last_movement_at IS 'Fecha real (occurred_at) del último movimiento del producto en ese almacén.';
