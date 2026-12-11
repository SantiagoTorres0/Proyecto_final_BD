\set ON_ERROR_STOP on
\i /scripts/semilla-hash.sql
SET search_path TO biblioteca, public;

BEGIN;
INSERT INTO cuenta_usuario (id_cuenta, perfil, login_nombre, login_contrasena)
VALUES
  (26, 'administrador'::tipo_perfil, 'admin',   :'hash_semilla'),
  (27, 'auditor'::tipo_perfil,       'auditor', :'hash_semilla')
ON CONFLICT (login_nombre) DO NOTHING;
COMMIT;