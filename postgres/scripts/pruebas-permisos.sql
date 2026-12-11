\set ON_ERROR_STOP on
\i /scripts/semilla-hash.sql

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
          'auth_info', 'historial_lector', 'cuentas_bibliotecario',
          'crear_cuenta_bibliotecario', 'crear_cuenta_lector',
          'registrar_prestamo', 'registrar_devolucion',
          'editar_cuenta_bibliotecario', 'desactivar_cuenta_bibliotecario',
          'desactivar_lector'
          )
        AND p.prosecdef
        AND r.rolname = 'biblioteca_fn_owner'
     ) <> 10 THEN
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

-- A. Positiva: un hash válido sí crea cuentas
SET ROLE biblioteca_bibliotecario;
SELECT biblioteca.crear_cuenta_lector(NULL, 9999999999, 'prueba.rollback@example.invalid',
       :'hash_semilla', 'Prueba', 'prueba.rollback@example.invalid', '3000000000', NULL);
RESET ROLE;

-- B. Dos préstamos de la misma unidad: el segundo debe dar BP001
SET ROLE biblioteca_bibliotecario;
DO $test$
DECLARE v_unidad varchar;
BEGIN
  SELECT codigo_unit INTO v_unidad
    FROM biblioteca.v_unidad WHERE disponibilidad LIMIT 1;
  PERFORM 1 FROM biblioteca.registrar_prestamo(1000000001, v_unidad, 1);
  BEGIN
    PERFORM 1 FROM biblioteca.registrar_prestamo(1000000002, v_unidad, 1);
    RAISE EXCEPTION 'FALLO: se prestó dos veces la misma unidad';
  EXCEPTION WHEN SQLSTATE 'BP001' THEN
    RAISE NOTICE 'OK: unidad ocupada (BP001)';
  END;
END
$test$;
RESET ROLE;

-- C. Operaciones fuera de perfil: todas deben dar 42501
DO $test$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('biblioteca_lector',        'SELECT 1 FROM biblioteca.prestamo'),
      ('biblioteca_lector',        'SELECT 1 FROM biblioteca.v_unidad'),
      ('biblioteca_bibliotecario', 'SELECT 1 FROM biblioteca.cuenta_usuario'),
      ('biblioteca_bibliotecario', 'UPDATE biblioteca.cuenta_usuario SET activo = activo WHERE false'),
      ('biblioteca_bibliotecario', 'SELECT 1 FROM biblioteca.reporte_morosos'),
      ('biblioteca_bibliotecario', 'SELECT biblioteca.cuentas_bibliotecario()'),
      ('biblioteca_administrador', 'UPDATE biblioteca.libro SET titulo = titulo WHERE false'),
      ('biblioteca_administrador', 'SELECT 1 FROM biblioteca.prestamo'),
      ('biblioteca_administrador', 'SELECT 1 FROM biblioteca.reporte_top_libros'),
      ('biblioteca_auditor',       'UPDATE biblioteca.prestamo SET fecha_devolucion = fecha_devolucion WHERE false'),
      ('biblioteca_auditor',       'SELECT 1 FROM biblioteca.cuenta_usuario'),
      ('biblioteca_api_login',     'SELECT 1 FROM biblioteca.cuenta_usuario'),
      ('biblioteca_api_login',     'SELECT biblioteca.historial_lector(0)')
  ) AS v(rol, sql_text)
  LOOP
    EXECUTE format('SET ROLE %I', r.rol);
    BEGIN
      EXECUTE r.sql_text;
      RAISE EXCEPTION 'FALLO: % pudo ejecutar: %', r.rol, r.sql_text;
    EXCEPTION WHEN insufficient_privilege THEN
      NULL;
    END;
    RESET ROLE;
  END LOOP;
  RAISE NOTICE 'OK: operaciones fuera de perfil denegadas (42501)';
END
$test$;

-- D. Ninguna función fuera de matriz es ejecutable (defensa contra PUBLIC)
DO $test$
DECLARE r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
      ('biblioteca_lector',        'biblioteca.registrar_prestamo(bigint, varchar, integer)'),
      ('biblioteca_lector',        'biblioteca.crear_cuenta_lector(integer, bigint, text, text, text, text, text, integer)'),
      ('biblioteca_lector',        'biblioteca.cuentas_bibliotecario()'),
      ('biblioteca_lector',        'biblioteca.auth_info(text)'),
      ('biblioteca_bibliotecario', 'biblioteca.cuentas_bibliotecario()'),
      ('biblioteca_bibliotecario', 'biblioteca.crear_cuenta_bibliotecario(integer, integer, text, text, text, integer)'),
      ('biblioteca_bibliotecario', 'biblioteca.desactivar_cuenta_bibliotecario(integer)'),
      ('biblioteca_administrador', 'biblioteca.registrar_prestamo(bigint, varchar, integer)'),
      ('biblioteca_administrador', 'biblioteca.historial_lector(bigint)'),
      ('biblioteca_auditor',       'biblioteca.registrar_devolucion(integer)'),
      ('biblioteca_api_login',     'biblioteca.historial_lector(bigint)')
  ) AS v(rol, fn)
  LOOP
    IF has_function_privilege(r.rol, r.fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'FALLO: % puede ejecutar %', r.rol, r.fn;
    END IF;
  END LOOP;
  RAISE NOTICE 'OK: ninguna función fuera de matriz es ejecutable';
END
$test$;

ROLLBACK;
