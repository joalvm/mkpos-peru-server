-- =============================================================================
-- indexes/02_access.sql — Índices de identidad y acceso.
-- =============================================================================

CREATE UNIQUE INDEX ux_users__username ON access.users (lower(username));
COMMENT ON INDEX access.ux_users__username IS 'Username único sin distinción de mayúsculas.';

CREATE UNIQUE INDEX ux_users__email ON access.users (lower(email)) WHERE email IS NOT NULL;
COMMENT ON INDEX access.ux_users__email IS 'Email único (cuando existe), sin distinción de mayúsculas.';

CREATE UNIQUE INDEX ux_roles__code ON access.roles (code);
COMMENT ON INDEX access.ux_roles__code IS 'Código de rol único (PROPIETARIO, ENCARGADO, CAJERO…).';

CREATE UNIQUE INDEX ux_permissions__code ON access.permissions (code);
COMMENT ON INDEX access.ux_permissions__code IS 'Código de permiso único (sales.create, cash.open…).';

CREATE INDEX ix_role_permissions__permission_id ON access.role_permissions (permission_id);
COMMENT ON INDEX access.ix_role_permissions__permission_id IS 'Índice de FK: la PK compuesta solo cubre role_id.';

CREATE UNIQUE INDEX ux_user_roles__assignment
    ON access.user_roles (user_id, role_id, branch_id) NULLS NOT DISTINCT;
COMMENT ON INDEX access.ux_user_roles__assignment IS
    'Evita asignaciones duplicadas; NULLS NOT DISTINCT trata branch_id NULL (todas las sucursales) como un valor: no se puede repetir el rol global.';

CREATE INDEX ix_user_roles__role_id ON access.user_roles (role_id);
COMMENT ON INDEX access.ix_user_roles__role_id IS 'Índice de FK role_id.';

CREATE INDEX ix_user_roles__branch_id ON access.user_roles (branch_id);
COMMENT ON INDEX access.ix_user_roles__branch_id IS 'Índice de FK branch_id.';

CREATE UNIQUE INDEX ux_refresh_tokens__token_hash ON access.refresh_tokens (token_hash);
COMMENT ON INDEX access.ux_refresh_tokens__token_hash IS 'Búsqueda del token presentado en /auth/refresh; único.';

CREATE INDEX ix_refresh_tokens__user_id ON access.refresh_tokens (user_id);
COMMENT ON INDEX access.ix_refresh_tokens__user_id IS 'Índice de FK: listar/revocar sesiones de un usuario.';

CREATE INDEX ix_refresh_tokens__family_id ON access.refresh_tokens (family_id);
COMMENT ON INDEX access.ix_refresh_tokens__family_id IS 'Revocación en bloque de la familia completa al detectar reuso de un token rotado.';

CREATE INDEX ix_refresh_tokens__replaced_by_id ON access.refresh_tokens (replaced_by_id)
    WHERE replaced_by_id IS NOT NULL;
COMMENT ON INDEX access.ix_refresh_tokens__replaced_by_id IS 'Índice de FK: recorrer la cadena de rotación al detectar reuso.';

CREATE INDEX ix_refresh_tokens__active_expiry ON access.refresh_tokens (expires_at)
    WHERE revoked_at IS NULL;
COMMENT ON INDEX access.ix_refresh_tokens__active_expiry IS 'Limpieza periódica de tokens vigentes ya expirados.';

CREATE INDEX ix_audit_events__created_at ON access.audit_events (created_at);
COMMENT ON INDEX access.ix_audit_events__created_at IS 'Línea de tiempo de auditoría (listados por fecha).';

CREATE INDEX ix_audit_events__actor_user_id ON access.audit_events (actor_user_id)
    WHERE actor_user_id IS NOT NULL;
COMMENT ON INDEX access.ix_audit_events__actor_user_id IS 'Qué hizo un usuario; parcial (NULL = acción del sistema). Sin FK a propósito: el registro es forense.';

CREATE INDEX ix_audit_events__subject ON access.audit_events (subject_type, subject_id);
COMMENT ON INDEX access.ix_audit_events__subject IS 'Historial de auditoría de una entidad concreta (p. ej. un usuario o una terminal).';
