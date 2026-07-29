-- =============================================================================
-- indexes/07_inventory.sql — Índices de inventario (kardex, proyección de
-- stock y conteos). Los únicos parciales sobre stock_movements son la
-- IDEMPOTENCIA SEMÁNTICA del push: aunque un evento duplicado esquivara la
-- dedup por event_id, la BD impide duplicar el efecto físico.
-- =============================================================================

CREATE INDEX ix_stock_movements__warehouse_product
    ON inventory.stock_movements (warehouse_id, product_id, occurred_at, id);
COMMENT ON INDEX inventory.ix_stock_movements__warehouse_product IS 'Kardex de un producto en un almacén (orden cronológico con id como desempate estable para paginar) y agregación de stock_levels; cubre además la FK warehouse_id.';

CREATE INDEX ix_stock_movements__product_id ON inventory.stock_movements (product_id);
COMMENT ON INDEX inventory.ix_stock_movements__product_id IS 'Índice de FK: movimientos de un producto en todos los almacenes.';

CREATE INDEX ix_stock_movements__sale_item_id ON inventory.stock_movements (sale_item_id)
    WHERE sale_item_id IS NOT NULL;
COMMENT ON INDEX inventory.ix_stock_movements__sale_item_id IS 'Índice de FK: trazabilidad venta → movimientos; parcial. Los únicos por tipo (VENTA/ANULACION_VENTA) no sirven para esta búsqueda genérica.';

CREATE UNIQUE INDEX ux_stock_movements__venta_per_sale_item
    ON inventory.stock_movements (sale_item_id) WHERE type = 'VENTA';
COMMENT ON INDEX inventory.ux_stock_movements__venta_per_sale_item IS 'Una línea de venta descuenta stock UNA sola vez: idempotencia semántica ante eventos duplicados.';

CREATE UNIQUE INDEX ux_stock_movements__anulacion_per_sale_item
    ON inventory.stock_movements (sale_item_id) WHERE type = 'ANULACION_VENTA';
COMMENT ON INDEX inventory.ux_stock_movements__anulacion_per_sale_item IS 'Una línea de venta se reingresa por anulación UNA sola vez: no hay doble reingreso.';

CREATE UNIQUE INDEX ux_stock_movements__compra_per_purchase_item
    ON inventory.stock_movements (purchase_item_id) WHERE purchase_item_id IS NOT NULL;
COMMENT ON INDEX inventory.ux_stock_movements__compra_per_purchase_item IS 'Una línea de compra ingresa stock UNA sola vez (la recepción es única); sirve además como índice de la FK.';

CREATE UNIQUE INDEX ux_stock_movements__ajuste_per_count_item
    ON inventory.stock_movements (inventory_count_item_id) WHERE inventory_count_item_id IS NOT NULL;
COMMENT ON INDEX inventory.ux_stock_movements__ajuste_per_count_item IS 'Una línea de conteo físico genera a lo sumo UN ajuste (el apply es único); sirve además como índice de la FK.';

CREATE UNIQUE INDEX ux_stock_movements__correction_per_movement
    ON inventory.stock_movements (corrects_movement_id) WHERE corrects_movement_id IS NOT NULL;
COMMENT ON INDEX inventory.ux_stock_movements__correction_per_movement IS 'Un movimiento puntual se revierte a lo sumo UNA vez (segunda corrección = corregir la corrección); sirve además como índice de la FK.';

CREATE INDEX ix_stock_movements__user_id ON inventory.stock_movements (user_id);
COMMENT ON INDEX inventory.ix_stock_movements__user_id IS 'Índice de FK: auditoría de movimientos por usuario.';

CREATE INDEX ix_warehouse_stock__product_id ON inventory.warehouse_stock (product_id);
COMMENT ON INDEX inventory.ix_warehouse_stock__product_id IS 'Índice de FK: stock de un producto en todos los almacenes (la PK compuesta solo cubre warehouse_id).';

CREATE UNIQUE INDEX ux_inventory_counts__open_per_warehouse
    ON inventory.inventory_counts (warehouse_id) WHERE status = 'EN_CURSO';
COMMENT ON INDEX inventory.ux_inventory_counts__open_per_warehouse IS 'A lo sumo un conteo físico en curso por almacén: dos conteos simultáneos del mismo stock se pisarían.';

CREATE INDEX ix_inventory_counts__warehouse_id ON inventory.inventory_counts (warehouse_id);
COMMENT ON INDEX inventory.ix_inventory_counts__warehouse_id IS 'Índice de FK completo: historial de conteos de un almacén (el único parcial no cubre aplicados/cancelados).';

CREATE INDEX ix_inventory_counts__created_by ON inventory.inventory_counts (created_by);
COMMENT ON INDEX inventory.ix_inventory_counts__created_by IS 'Índice de FK created_by.';

CREATE INDEX ix_inventory_counts__applied_by ON inventory.inventory_counts (applied_by)
    WHERE applied_by IS NOT NULL;
COMMENT ON INDEX inventory.ix_inventory_counts__applied_by IS 'Índice de FK applied_by; parcial.';

CREATE INDEX ix_inventory_counts__cancelled_by ON inventory.inventory_counts (cancelled_by)
    WHERE cancelled_by IS NOT NULL;
COMMENT ON INDEX inventory.ix_inventory_counts__cancelled_by IS 'Índice de FK cancelled_by; parcial.';

CREATE UNIQUE INDEX ux_inventory_count_items__product_per_count
    ON inventory.inventory_count_items (inventory_count_id, product_id);
COMMENT ON INDEX inventory.ux_inventory_count_items__product_per_count IS 'Un producto se cuenta una sola vez por conteo; cubre además la FK inventory_count_id.';

CREATE INDEX ix_inventory_count_items__product_id ON inventory.inventory_count_items (product_id);
COMMENT ON INDEX inventory.ix_inventory_count_items__product_id IS 'Índice de FK: historial de conteos de un producto.';
