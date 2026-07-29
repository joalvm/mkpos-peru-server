-- =============================================================================
-- indexes/09_purchases.sql — Índices de proveedores y compras.
-- =============================================================================

CREATE UNIQUE INDEX ux_suppliers__ruc ON purchases.suppliers (ruc) WHERE ruc IS NOT NULL;
COMMENT ON INDEX purchases.ux_suppliers__ruc IS 'RUC único cuando existe; parcial porque los puestos del mayorista pueden no tener.';

CREATE INDEX ix_purchases__branch_id ON purchases.purchases (branch_id);
COMMENT ON INDEX purchases.ix_purchases__branch_id IS 'Índice de FK: compras por sucursal (dueña financiera del gasto).';

CREATE INDEX ix_purchases__warehouse_id ON purchases.purchases (warehouse_id);
COMMENT ON INDEX purchases.ix_purchases__warehouse_id IS 'Índice de FK: compras por almacén receptor.';

CREATE INDEX ix_purchases__supplier_id ON purchases.purchases (supplier_id) WHERE supplier_id IS NOT NULL;
COMMENT ON INDEX purchases.ix_purchases__supplier_id IS 'Índice de FK: historial por proveedor; parcial.';

CREATE UNIQUE INDEX ux_purchases__doc_per_supplier
    ON purchases.purchases (supplier_id, doc_reference)
    WHERE supplier_id IS NOT NULL AND doc_reference IS NOT NULL;
COMMENT ON INDEX purchases.ux_purchases__doc_per_supplier IS 'El mismo documento de un proveedor no se registra dos veces (evita duplicar una factura por descuido); parcial: solo aplica cuando ambos datos existen.';

CREATE INDEX ix_purchases__created_by ON purchases.purchases (created_by);
COMMENT ON INDEX purchases.ix_purchases__created_by IS 'Índice de FK created_by.';

CREATE INDEX ix_purchase_items__purchase_id ON purchases.purchase_items (purchase_id);
COMMENT ON INDEX purchases.ix_purchase_items__purchase_id IS 'Índice de FK: líneas de una compra.';

CREATE INDEX ix_purchase_items__product_id ON purchases.purchase_items (product_id);
COMMENT ON INDEX purchases.ix_purchase_items__product_id IS 'Índice de FK: historial de costos de un producto.';

CREATE INDEX ix_purchase_items__product_presentation_id ON purchases.purchase_items (product_presentation_id);
COMMENT ON INDEX purchases.ix_purchase_items__product_presentation_id IS 'Índice de FK: compras por presentación (a qué formato conviene comprar).';
