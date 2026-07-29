-- =============================================================================
-- triggers/04_catalog.sql — Triggers del catálogo (todo el catálogo baja al POS
-- por pull: cada tabla lleva updated_at + publicación en sync.changefeed).
-- =============================================================================

CREATE TRIGGER trg_product_categories__set_updated_at
    BEFORE UPDATE ON catalog.product_categories
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_product_categories__set_updated_at ON catalog.product_categories IS
    'Mantiene product_categories.updated_at en cada modificación.';

CREATE TRIGGER trg_product_categories__track_change
    AFTER INSERT OR UPDATE ON catalog.product_categories
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_product_categories__track_change ON catalog.product_categories IS
    'Publica altas y cambios de categorías en sync.changefeed para el pull del POS.';

CREATE TRIGGER trg_brands__set_updated_at
    BEFORE UPDATE ON catalog.brands
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_brands__set_updated_at ON catalog.brands IS
    'Mantiene brands.updated_at en cada modificación.';

CREATE TRIGGER trg_brands__track_change
    AFTER INSERT OR UPDATE ON catalog.brands
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_brands__track_change ON catalog.brands IS
    'Publica altas y cambios de marcas en sync.changefeed para el pull del POS.';

CREATE TRIGGER trg_products__set_updated_at
    BEFORE UPDATE ON catalog.products
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_products__set_updated_at ON catalog.products IS
    'Mantiene products.updated_at en cada modificación.';

CREATE TRIGGER trg_products__track_change
    AFTER INSERT OR UPDATE ON catalog.products
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_products__track_change ON catalog.products IS
    'Publica altas y cambios de productos en sync.changefeed; llegan a las terminales en el siguiente pull.';

CREATE TRIGGER trg_product_presentations__set_updated_at
    BEFORE UPDATE ON catalog.product_presentations
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_product_presentations__set_updated_at ON catalog.product_presentations IS
    'Mantiene product_presentations.updated_at en cada modificación.';

CREATE TRIGGER trg_product_presentations__track_change
    AFTER INSERT OR UPDATE ON catalog.product_presentations
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_product_presentations__track_change ON catalog.product_presentations IS
    'Publica presentaciones en sync.changefeed; así los cambios de PRECIO llegan a las terminales en el siguiente pull.';

CREATE TRIGGER trg_product_barcodes__set_updated_at
    BEFORE UPDATE ON catalog.product_barcodes
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
COMMENT ON TRIGGER trg_product_barcodes__set_updated_at ON catalog.product_barcodes IS
    'Mantiene product_barcodes.updated_at en cada modificación.';

CREATE TRIGGER trg_product_barcodes__track_change
    AFTER INSERT OR UPDATE ON catalog.product_barcodes
    FOR EACH ROW EXECUTE FUNCTION sync.track_change();
COMMENT ON TRIGGER trg_product_barcodes__track_change ON catalog.product_barcodes IS
    'Publica altas y bajas (soft delete) de códigos de barras en sync.changefeed para el pull del POS.';
