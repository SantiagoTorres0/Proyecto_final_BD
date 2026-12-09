\set ON_ERROR_STOP on

-- Ejecutar como propietario de la base:
--   docker compose exec postgres psql -U curso -d curso -f /scripts/roles.sql
--   docker compose exec postgres psql -U curso -d curso -f /scripts/pruebas-permisos.sql
--
-- Las operaciones denegadas se capturan y deben producir SQLSTATE 42501.

DO $test$
BEGIN
  IF (SELECT count(*) FROM pg_roles WHERE rolname IN (
        'biblioteca_lector',
        'biblioteca_bibliotecario',
        'biblioteca_administrador',
        'biblioteca_auditor',
        'biblioteca_api_login'
      )) <> 5
     OR EXISTS (
       SELECT 1
       FROM pg_roles
       WHERE rolname IN (
         'biblioteca_lector',
         'biblioteca_bibliotecario',
         'biblioteca_administrador',
         'biblioteca_auditor',
         'biblioteca_api_login'
       )
         AND (NOT rolcanlogin OR rolsuper OR rolinherit)
     ) THEN
    RAISE EXCEPTION 'FALLO: roles ausentes o con privilegios de servidor';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM pg_roles
    WHERE rolname = 'biblioteca_fn_owner'
      AND NOT rolcanlogin
      AND NOT rolsuper
      AND NOT rolinherit
  ) THEN
    RAISE EXCEPTION 'FALLO: el propietario de SECURITY DEFINER no es restringido';
  END IF;
  IF (SELECT count(*)
      FROM pg_proc AS p
      JOIN pg_namespace AS n ON n.oid = p.pronamespace
      JOIN pg_roles AS r ON r.oid = p.proowner
      WHERE n.nspname = 'biblioteca'
        AND p.proname IN (
          'auth_info',
          'historial_lector',
          'cuentas_bibliotecario',
          'crear_cuenta_bibliotecario',
          'crear_cuenta_lector'
        )
        AND p.prosecdef
        AND r.rolname = 'biblioteca_fn_owner'
     ) <> 5 THEN
    RAISE EXCEPTION 'FALLO: funciones SECURITY DEFINER con propietario inesperado';
  END IF;
  RAISE NOTICE 'OK: cinco roles LOGIN, no-superusuario y sin herencia';
END
$test$;

BEGIN;

SET ROLE biblioteca_lector;
SELECT count(*) AS catalogo_accesible FROM biblioteca.catalogo_libros;
SELECT count(*) AS historial_accesible
FROM biblioteca.historial_lector(0);
DO $test$
BEGIN
  PERFORM count(*) FROM biblioteca.lector;
  RAISE EXCEPTION 'FALLO: el lector pudo consultar lector';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el lector no puede consultar lector (42501)';
END
$test$;
RESET ROLE;

SET ROLE biblioteca_bibliotecario;
SELECT count(*) AS lectores_visibles FROM biblioteca.lector;
UPDATE biblioteca.libro SET titulo = titulo WHERE false;
DO $test$
BEGIN
  PERFORM biblioteca.crear_cuenta_lector(
    -1, -1, 'login-invalido', 'no-es-bcrypt',
    'Prueba', 'test@example.invalid', '12345678', NULL
  );
  RAISE EXCEPTION 'FALLO: se acepto una contraseña sin hash bcrypt';
EXCEPTION WHEN invalid_parameter_value THEN
  RAISE NOTICE 'OK: el alta de lector exige hash bcrypt (22023)';
END
$test$;
DO $test$
BEGIN
  DELETE FROM biblioteca.prestamo WHERE false;
  RAISE EXCEPTION 'FALLO: el bibliotecario pudo borrar prestamos';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el bibliotecario no puede borrar prestamos (42501)';
END
$test$;
DO $test$
BEGIN
  PERFORM count(*) FROM biblioteca.cuenta_usuario;
  RAISE EXCEPTION 'FALLO: el bibliotecario pudo consultar cuentas';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el bibliotecario no puede consultar cuentas (42501)';
END
$test$;
RESET ROLE;

SET ROLE biblioteca_administrador;
SELECT count(*) AS cuentas_bibliotecario_visibles
FROM biblioteca.cuentas_bibliotecario();
DO $test$
BEGIN
  PERFORM biblioteca.crear_cuenta_bibliotecario(
    -1, -1, 'login-invalido', 'no-es-bcrypt', 'Prueba', NULL
  );
  RAISE EXCEPTION 'FALLO: se acepto una contraseña sin hash bcrypt';
EXCEPTION WHEN invalid_parameter_value THEN
  RAISE NOTICE 'OK: el alta exige hash bcrypt (22023)';
END
$test$;
DO $test$
BEGIN
  PERFORM count(*) FROM biblioteca.cuenta_usuario;
  RAISE EXCEPTION 'FALLO: el administrador pudo consultar cuentas directamente';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el administrador no puede consultar hashes (42501)';
END
$test$;
DO $test$
BEGIN
  PERFORM * FROM biblioteca.reporte_top_libros;
  RAISE EXCEPTION 'FALLO: el administrador pudo leer reportes';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el administrador no puede leer reportes (42501)';
END
$test$;
RESET ROLE;

SET ROLE biblioteca_auditor;
SELECT count(*) AS libros_reportados FROM biblioteca.reporte_top_libros;
SELECT count(*) AS lectores_reportados
FROM biblioteca.reporte_lectores_que_mas_leen;
SELECT count(*) AS morosos_reportados FROM biblioteca.reporte_morosos;
SELECT count(*) AS avisos_reportados FROM biblioteca.reporte_avisos_mora;
DO $test$
BEGIN
  PERFORM count(*) FROM biblioteca.prestamo;
  RAISE EXCEPTION 'FALLO: el auditor pudo consultar prestamo';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el auditor no puede consultar prestamo directamente (42501)';
END
$test$;
RESET ROLE;

SET ROLE biblioteca_api_login;
SELECT count(*) AS funcion_login_disponible
FROM biblioteca.auth_info('__usuario_de_prueba_inexistente__');
DO $test$
BEGIN
  PERFORM count(*) FROM biblioteca.cuenta_usuario;
  RAISE EXCEPTION 'FALLO: el rol de login pudo consultar cuenta_usuario';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'OK: el rol de login solo usa auth_info (42501)';
END
$test$;
RESET ROLE;

ROLLBACK;
