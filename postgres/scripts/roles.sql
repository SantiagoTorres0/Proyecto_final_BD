\set ON_ERROR_STOP on

-- =============================================================================
-- roles.sql — Roles, vistas, rutinas encapsuladas y privilegios (Hito 5)
-- =============================================================================
DO $roles$
DECLARE
  rol record;
BEGIN
  FOR rol IN
    SELECT * FROM (VALUES
      ('biblioteca_lector',        'lector_dev'),
      ('biblioteca_bibliotecario', 'bibliotecario_dev'),
      ('biblioteca_administrador', 'administrador_dev'),
      ('biblioteca_auditor',       'auditor_dev'),
      ('biblioteca_api_login',     'api_login_dev')
    ) AS r(nombre, contrasena)
  LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = rol.nombre) THEN
      EXECUTE format(
        'CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION PASSWORD %L',
        rol.nombre, rol.contrasena
      );
    ELSE
      EXECUTE format(
        'ALTER ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION PASSWORD %L',
        rol.nombre, rol.contrasena
      );
    END IF;
  END LOOP;
END
$roles$;

DO $owner$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'biblioteca_fn_owner') THEN
    CREATE ROLE biblioteca_fn_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION;
  ELSE
    ALTER ROLE biblioteca_fn_owner NOLOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT NOREPLICATION;
  END IF;
END
$owner$;

REVOKE ALL ON SCHEMA biblioteca FROM PUBLIC;
GRANT USAGE ON SCHEMA biblioteca TO
  biblioteca_lector,
  biblioteca_bibliotecario,
  biblioteca_administrador,
  biblioteca_auditor,
  biblioteca_api_login;
GRANT USAGE, CREATE ON SCHEMA biblioteca TO biblioteca_fn_owner;
REVOKE CREATE ON SCHEMA biblioteca FROM
  biblioteca_lector,
  biblioteca_bibliotecario,
  biblioteca_administrador,
  biblioteca_auditor,
  biblioteca_api_login;

REVOKE ALL PRIVILEGES ON ALL TABLES IN SCHEMA biblioteca FROM PUBLIC,
  biblioteca_lector, biblioteca_bibliotecario, biblioteca_administrador,
  biblioteca_auditor, biblioteca_api_login;
REVOKE ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA biblioteca FROM PUBLIC,
  biblioteca_lector, biblioteca_bibliotecario, biblioteca_administrador,
  biblioteca_auditor, biblioteca_api_login;
REVOKE EXECUTE ON ALL ROUTINES IN SCHEMA biblioteca FROM PUBLIC,
  biblioteca_lector, biblioteca_bibliotecario, biblioteca_administrador,
  biblioteca_auditor, biblioteca_api_login;

-- -----------------------------------------------------------------------------
-- Vistas (Catálogo y 4 Reportes del Auditor)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW biblioteca.catalogo_libros AS
SELECT l.codigo,
       l.isbn,
       l.titulo,
       l.edicion,
       g.nombre AS genero,
       e.nombre AS editorial,
       COALESCE(array_agg(DISTINCT a.nombre)
         FILTER (WHERE a.id_autor IS NOT NULL), ARRAY[]::varchar[]) AS autores,
       count(DISTINCT u.codigo_unit)::integer AS ejemplares,
       count(DISTINCT u.codigo_unit) FILTER (WHERE vu.disponibilidad)::integer AS disponibles
FROM biblioteca.libro AS l
JOIN biblioteca.genero AS g ON g.id_genero = l.id_genero
JOIN biblioteca.editorial AS e ON e.id_editorial = l.id_editorial
LEFT JOIN biblioteca.libro_autor AS la ON la.codigo_libro = l.codigo
LEFT JOIN biblioteca.autor AS a ON a.id_autor = la.id_autor
LEFT JOIN biblioteca.unidad AS u ON u.codigo_libro = l.codigo
LEFT JOIN biblioteca.v_unidad AS vu ON vu.codigo_unit = u.codigo_unit
WHERE l.activo
GROUP BY l.codigo, l.isbn, l.titulo, l.edicion, g.nombre, e.nombre;

CREATE OR REPLACE VIEW biblioteca.reporte_top_libros AS
SELECT l.codigo,
       l.titulo,
       count(*)::integer AS total_prestamos
FROM biblioteca.prestamo AS p
JOIN biblioteca.unidad AS u ON u.codigo_unit = p.codigo
JOIN biblioteca.libro AS l ON l.codigo = u.codigo_libro
GROUP BY l.codigo, l.titulo
ORDER BY total_prestamos DESC, l.titulo
LIMIT 20;

CREATE OR REPLACE VIEW biblioteca.reporte_lectores_que_mas_leen AS
WITH conteo AS (
  SELECT p.id_lector, count(*)::integer AS libros_devueltos
  FROM biblioteca.prestamo AS p
  WHERE p.fecha_devolucion IS NOT NULL
  GROUP BY p.id_lector
)
SELECT l.documento,
       l.nombre AS lector,
       c.libros_devueltos
FROM conteo AS c
JOIN biblioteca.lector AS l ON l.documento = c.id_lector
WHERE c.libros_devueltos = (SELECT max(libros_devueltos) FROM conteo);

CREATE OR REPLACE VIEW biblioteca.reporte_morosos AS
SELECT DISTINCT l.documento,
       l.nombre AS lector
FROM biblioteca.v_prestamo_en_mora AS m
JOIN biblioteca.lector AS l ON l.documento = m.id_lector;

CREATE OR REPLACE VIEW biblioteca.reporte_avisos_mora AS
SELECT l.documento,
       l.nombre AS nombre_lector,
       l.correo,
       l.telefono,
       b.titulo,
       m.fecha_esperada_devolucion,
       m.dias_mora
FROM biblioteca.v_prestamo_en_mora AS m
JOIN biblioteca.lector AS l ON l.documento = m.id_lector
JOIN biblioteca.unidad AS u ON u.codigo_unit = m.codigo
JOIN biblioteca.libro AS b ON b.codigo = u.codigo_libro;

-- -----------------------------------------------------------------------------
-- Funciones SECURITY DEFINER (puertas controladas a tablas sensibles)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION biblioteca.auth_info(p_login text)
RETURNS TABLE (
  id_cuenta integer,
  perfil text,
  password_hash text,
  lector_documento bigint,
  id_empleado integer
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
  SELECT c.id_cuenta,
         c.perfil::text,
         c.login_contrasena,
         l.documento,
         b.id_empleado
  FROM biblioteca.cuenta_usuario AS c
  LEFT JOIN biblioteca.lector AS l ON l.id_cuenta = c.id_cuenta
  LEFT JOIN biblioteca.bibliotecario AS b ON b.id_cuenta = c.id_cuenta
  WHERE c.login_nombre = p_login
    AND c.activo
$function$;

CREATE OR REPLACE FUNCTION biblioteca.historial_lector(p_documento bigint)
RETURNS TABLE (
  id_prestamo integer,
  fecha_prestamo date,
  fecha_devolucion date,
  codigo_unit varchar,
  titulo varchar,
  fecha_esperada date,
  en_mora boolean
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
  SELECT p.id_prestamo,
         p.fecha_prestamo,
         p.fecha_devolucion,
         p.codigo,
         l.titulo,
         p.fecha_prestamo + biblioteca.plazo_prestamo_dias(),
         p.fecha_devolucion IS NULL
           AND p.fecha_prestamo + biblioteca.plazo_prestamo_dias() < CURRENT_DATE
  FROM biblioteca.prestamo AS p
  JOIN biblioteca.unidad AS u ON u.codigo_unit = p.codigo
  JOIN biblioteca.libro AS l ON l.codigo = u.codigo_libro
  WHERE p.id_lector = p_documento
  ORDER BY p.fecha_prestamo DESC, p.id_prestamo DESC
$function$;

DROP FUNCTION IF EXISTS biblioteca.cuentas_bibliotecario();
DROP FUNCTION IF EXISTS biblioteca.registrar_devolucion(integer);
CREATE OR REPLACE FUNCTION biblioteca.cuentas_bibliotecario()
RETURNS TABLE (
  id_cuenta    integer,
  login_nombre varchar,
  nombre       varchar,
  id_empleado  integer,
  activo       boolean
)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
  SELECT c.id_cuenta, c.login_nombre, b.nombre, b.id_empleado, c.activo
  FROM biblioteca.cuenta_usuario AS c
  JOIN biblioteca.bibliotecario AS b ON b.id_cuenta = c.id_cuenta
  WHERE c.perfil = 'bibliotecario'::biblioteca.tipo_perfil
  ORDER BY c.id_cuenta
$function$;

CREATE OR REPLACE FUNCTION biblioteca.crear_cuenta_bibliotecario(
  p_id_cuenta integer,
  p_id_empleado integer,
  p_login text,
  p_password_hash text,
  p_nombre text,
  p_creado_por integer
)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
DECLARE
  v_id_cuenta integer;
  v_id_empleado integer;
BEGIN
  IF p_password_hash !~ '^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'La contraseña debe llegar como hash bcrypt';
  END IF;

  v_id_cuenta := COALESCE(p_id_cuenta, (SELECT COALESCE(MAX(id_cuenta), 0) + 1 FROM biblioteca.cuenta_usuario));
  v_id_empleado := COALESCE(p_id_empleado, (SELECT COALESCE(MAX(id_empleado), 0) + 1 FROM biblioteca.bibliotecario));

  INSERT INTO biblioteca.cuenta_usuario (id_cuenta, perfil, login_nombre, login_contrasena, creado_por)
  VALUES (v_id_cuenta, 'bibliotecario', p_login, p_password_hash, p_creado_por);

  INSERT INTO biblioteca.bibliotecario (id_empleado, id_cuenta, nombre)
  VALUES (v_id_empleado, v_id_cuenta, p_nombre);

  RETURN v_id_cuenta;
END
$function$;

CREATE OR REPLACE FUNCTION biblioteca.crear_cuenta_lector(
  p_id_cuenta integer,
  p_documento bigint,
  p_login text,
  p_password_hash text,
  p_nombre text,
  p_correo text,
  p_telefono text,
  p_creado_por integer
)
RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
DECLARE
  v_id_cuenta integer;
BEGIN
  IF p_password_hash !~ '^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$' THEN
    RAISE EXCEPTION USING ERRCODE = '22023', MESSAGE = 'La contraseña debe llegar como hash bcrypt';
  END IF;

  v_id_cuenta := COALESCE(p_id_cuenta, (SELECT COALESCE(MAX(id_cuenta), 0) + 1 FROM biblioteca.cuenta_usuario));

  INSERT INTO biblioteca.cuenta_usuario (id_cuenta, perfil, login_nombre, login_contrasena, creado_por)
  VALUES (v_id_cuenta, 'lector', p_login, p_password_hash, p_creado_por);

  INSERT INTO biblioteca.lector (documento, id_cuenta, nombre, correo, telefono)
  VALUES (p_documento, v_id_cuenta, p_nombre, p_correo, p_telefono);

  RETURN v_id_cuenta;
END
$function$;

-- Registra un préstamo aplicando las reglas de negocio (mora, máx 3, unidad libre)
CREATE OR REPLACE FUNCTION biblioteca.registrar_prestamo(
  p_documento   bigint,
  p_codigo_unit varchar,
  p_id_empleado integer
)
RETURNS TABLE (
  id_prestamo    integer,
  fecha_prestamo date,
  fecha_esperada date,
  id_lector      bigint,
  codigo         varchar,
  id_empleado    integer
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
DECLARE
  v_id integer;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM biblioteca.lector AS l
                  WHERE l.documento = p_documento) THEN
    RAISE EXCEPTION 'El lector % no existe', p_documento USING ERRCODE = 'BP008';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM biblioteca.unidad AS u
                  WHERE u.codigo_unit = p_codigo_unit) THEN
    RAISE EXCEPTION 'La unidad % no existe', p_codigo_unit USING ERRCODE = 'BP008';
  END IF;

  -- Evita que dos préstamos simultáneos obtengan el mismo id_prestamo
  PERFORM pg_advisory_xact_lock(hashtext('biblioteca.prestamo.id'));

  SELECT COALESCE(MAX(pr.id_prestamo), 0) + 1 INTO v_id
    FROM biblioteca.prestamo AS pr;

  -- Las reglas de negocio (BP001 a BP007) las aplica trg_validar_prestamo
  INSERT INTO biblioteca.prestamo
         (id_prestamo, fecha_prestamo, fecha_devolucion, id_lector, codigo, id_empleado)
  VALUES (v_id, CURRENT_DATE, NULL, p_documento, p_codigo_unit, p_id_empleado);

  RETURN QUERY
  SELECT v_id, CURRENT_DATE, CURRENT_DATE + biblioteca.plazo_prestamo_dias(),
         p_documento, p_codigo_unit, p_id_empleado;
END
$function$;

-- Registra la devolución de un préstamo abierto

CREATE OR REPLACE FUNCTION biblioteca.registrar_devolucion(p_id_prestamo integer)
RETURNS TABLE (
  id_prestamo integer,
  fecha_prestamo date,
  fecha_devolucion date,
  id_lector bigint,
  codigo varchar
)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
BEGIN
  UPDATE biblioteca.prestamo AS p
  SET fecha_devolucion = CURRENT_DATE
  WHERE p.id_prestamo = p_id_prestamo
    AND p.fecha_devolucion IS NULL;

    IF NOT FOUND THEN
     RAISE EXCEPTION 'El préstamo % no existe o ya fue devuelto', p_id_prestamo
        USING ERRCODE = 'BP005';
    END IF;

  RETURN QUERY
  SELECT p.id_prestamo, p.fecha_prestamo, p.fecha_devolucion, p.id_lector, p.codigo
  FROM biblioteca.prestamo AS p
  WHERE p.id_prestamo = p_id_prestamo;
END
$function$;

CREATE OR REPLACE FUNCTION biblioteca.desactivar_lector(p_documento bigint)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
DECLARE
  v_id_cuenta integer;
BEGIN
  UPDATE biblioteca.lector AS l
     SET activo = false
   WHERE l.documento = p_documento
  RETURNING l.id_cuenta INTO v_id_cuenta;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'El lector % no existe', p_documento USING ERRCODE = 'BP008';
  END IF;

  -- Mismo estado en la cuenta, para que no pueda iniciar sesión
  UPDATE biblioteca.cuenta_usuario AS c
     SET activo = false
   WHERE c.id_cuenta = v_id_cuenta;
END
$function$;

-- Reactivar lector

CREATE OR REPLACE FUNCTION biblioteca.reactivar_lector(p_documento bigint)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
DECLARE
  v_id_cuenta integer;
BEGIN
  UPDATE biblioteca.lector AS l
     SET activo = true
   WHERE l.documento = p_documento
  RETURNING l.id_cuenta INTO v_id_cuenta;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'El lector % no existe', p_documento USING ERRCODE = 'BP008';
  END IF;

  UPDATE biblioteca.cuenta_usuario AS c
     SET activo = true
   WHERE c.id_cuenta = v_id_cuenta;
END
$function$;

ALTER FUNCTION biblioteca.reactivar_lector(bigint) OWNER TO biblioteca_fn_owner;
REVOKE EXECUTE ON FUNCTION biblioteca.reactivar_lector(bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION biblioteca.reactivar_lector(bigint) TO biblioteca_bibliotecario;

CREATE OR REPLACE FUNCTION biblioteca.reactivar_cuenta_bibliotecario(p_id_cuenta integer)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
BEGIN
  UPDATE biblioteca.cuenta_usuario AS c
     SET activo = true
   WHERE c.id_cuenta = p_id_cuenta
     AND c.perfil = 'bibliotecario'::biblioteca.tipo_perfil;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cuenta % no es de bibliotecario', p_id_cuenta
      USING ERRCODE = 'BP008';
  END IF;
END
$function$;

ALTER FUNCTION biblioteca.reactivar_cuenta_bibliotecario(integer) OWNER TO biblioteca_fn_owner;
REVOKE EXECUTE ON FUNCTION biblioteca.reactivar_cuenta_bibliotecario(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION biblioteca.reactivar_cuenta_bibliotecario(integer) TO biblioteca_administrador;

CREATE OR REPLACE FUNCTION biblioteca.editar_cuenta_bibliotecario(
  p_id_cuenta integer,
  p_login     text,
  p_nombre    text
)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM biblioteca.cuenta_usuario AS c
                  WHERE c.id_cuenta = p_id_cuenta
                    AND c.perfil = 'bibliotecario'::biblioteca.tipo_perfil) THEN
    RAISE EXCEPTION 'La cuenta % no es de bibliotecario', p_id_cuenta
      USING ERRCODE = 'BP008';
  END IF;

  UPDATE biblioteca.cuenta_usuario AS c
     SET login_nombre = COALESCE(p_login, c.login_nombre)
   WHERE c.id_cuenta = p_id_cuenta;

  UPDATE biblioteca.bibliotecario AS b
     SET nombre = COALESCE(p_nombre, b.nombre)
   WHERE b.id_cuenta = p_id_cuenta;
END
$function$;

CREATE OR REPLACE FUNCTION biblioteca.desactivar_cuenta_bibliotecario(p_id_cuenta integer)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
BEGIN
  UPDATE biblioteca.cuenta_usuario AS c
     SET activo = false
   WHERE c.id_cuenta = p_id_cuenta
     AND c.perfil = 'bibliotecario'::biblioteca.tipo_perfil;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'La cuenta % no es de bibliotecario', p_id_cuenta
      USING ERRCODE = 'BP008';
  END IF;
END
$function$;

REVOKE EXECUTE ON ALL ROUTINES IN SCHEMA biblioteca FROM PUBLIC;

-- -----------------------------------------------------------------------------
-- Permisos mínimos para biblioteca_fn_owner y cambio de dueño
-- -----------------------------------------------------------------------------
GRANT SELECT (activo)       ON biblioteca.cuenta_usuario TO biblioteca_fn_owner;
GRANT SELECT (activo)       ON biblioteca.lector         TO biblioteca_fn_owner;
GRANT UPDATE (activo)       ON biblioteca.cuenta_usuario TO biblioteca_fn_owner;
GRANT UPDATE (activo)       ON biblioteca.lector         TO biblioteca_fn_owner;
GRANT UPDATE (login_nombre) ON biblioteca.cuenta_usuario TO biblioteca_fn_owner;
GRANT UPDATE (nombre)       ON biblioteca.bibliotecario  TO biblioteca_fn_owner;
GRANT SELECT (id_cuenta, perfil, login_nombre, login_contrasena) ON biblioteca.cuenta_usuario TO biblioteca_fn_owner;
GRANT SELECT (id_cuenta, documento) ON biblioteca.lector TO biblioteca_fn_owner;
GRANT SELECT (id_cuenta, id_empleado, nombre) ON biblioteca.bibliotecario TO biblioteca_fn_owner;
GRANT INSERT (id_cuenta, perfil, login_nombre, login_contrasena, creado_por) ON biblioteca.cuenta_usuario TO biblioteca_fn_owner;
GRANT INSERT (id_empleado, id_cuenta, nombre) ON biblioteca.bibliotecario TO biblioteca_fn_owner;
GRANT INSERT (documento, id_cuenta, nombre, correo, telefono) ON biblioteca.lector TO biblioteca_fn_owner;
GRANT SELECT, INSERT ON biblioteca.prestamo TO biblioteca_fn_owner;
GRANT UPDATE (fecha_devolucion) ON biblioteca.prestamo TO biblioteca_fn_owner;
GRANT SELECT ON biblioteca.unidad, biblioteca.libro, biblioteca.v_prestamo_en_mora TO biblioteca_fn_owner;
GRANT EXECUTE ON FUNCTION biblioteca.plazo_prestamo_dias() TO biblioteca_fn_owner;

ALTER FUNCTION biblioteca.desactivar_lector(bigint) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.editar_cuenta_bibliotecario(integer, text, text) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.desactivar_cuenta_bibliotecario(integer) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.auth_info(text) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.historial_lector(bigint) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.cuentas_bibliotecario() OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.crear_cuenta_bibliotecario(integer, integer, text, text, text, integer) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.crear_cuenta_lector(integer, bigint, text, text, text, text, text, integer) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.registrar_prestamo(bigint, varchar, integer) OWNER TO biblioteca_fn_owner;
ALTER FUNCTION biblioteca.registrar_devolucion(integer) OWNER TO biblioteca_fn_owner;

REVOKE CREATE ON SCHEMA biblioteca FROM biblioteca_fn_owner;

-- -----------------------------------------------------------------------------
-- Matriz final de privilegios por rol
-- -----------------------------------------------------------------------------
GRANT SELECT ON biblioteca.catalogo_libros TO biblioteca_lector, biblioteca_bibliotecario;
GRANT EXECUTE ON FUNCTION biblioteca.historial_lector(bigint) TO biblioteca_lector;
GRANT EXECUTE ON FUNCTION biblioteca.plazo_prestamo_dias() TO biblioteca_lector, biblioteca_bibliotecario, biblioteca_auditor;
GRANT EXECUTE ON FUNCTION biblioteca.auth_info(text) TO biblioteca_api_login;
GRANT EXECUTE ON FUNCTION biblioteca.cuentas_bibliotecario() TO biblioteca_administrador;
GRANT EXECUTE ON FUNCTION biblioteca.crear_cuenta_bibliotecario(integer, integer, text, text, text, integer) TO biblioteca_administrador;
GRANT EXECUTE ON FUNCTION biblioteca.crear_cuenta_lector(integer, bigint, text, text, text, text, text, integer) TO biblioteca_bibliotecario;
GRANT EXECUTE ON FUNCTION biblioteca.registrar_prestamo(bigint, varchar, integer) TO biblioteca_bibliotecario;
GRANT EXECUTE ON FUNCTION biblioteca.registrar_devolucion(integer) TO biblioteca_bibliotecario;
GRANT UPDATE (activo) ON biblioteca.libro TO biblioteca_bibliotecario;
GRANT EXECUTE ON FUNCTION biblioteca.desactivar_lector(bigint) TO biblioteca_bibliotecario;
GRANT EXECUTE ON FUNCTION biblioteca.editar_cuenta_bibliotecario(integer, text, text),
                          biblioteca.desactivar_cuenta_bibliotecario(integer)
  TO biblioteca_administrador;

GRANT SELECT ON
  biblioteca.lector,
  biblioteca.bibliotecario,
  biblioteca.editorial,
  biblioteca.genero,
  biblioteca.autor,
  biblioteca.libro,
  biblioteca.libro_autor,
  biblioteca.unidad,
  biblioteca.prestamo,
  biblioteca.v_unidad,
  biblioteca.v_prestamo_en_mora
TO biblioteca_bibliotecario;

GRANT INSERT (nombre) ON biblioteca.editorial, biblioteca.genero, biblioteca.autor TO biblioteca_bibliotecario;
GRANT UPDATE (nombre) ON biblioteca.editorial, biblioteca.genero, biblioteca.autor TO biblioteca_bibliotecario;
GRANT INSERT (codigo, isbn, titulo, edicion, id_genero, id_editorial) ON biblioteca.libro TO biblioteca_bibliotecario;
GRANT UPDATE (titulo, edicion, id_genero, id_editorial) ON biblioteca.libro TO biblioteca_bibliotecario;
GRANT INSERT (codigo_libro, id_autor) ON biblioteca.libro_autor TO biblioteca_bibliotecario;
GRANT DELETE ON biblioteca.libro_autor TO biblioteca_bibliotecario;
GRANT INSERT (codigo_unit, codigo_libro) ON biblioteca.unidad TO biblioteca_bibliotecario;
GRANT UPDATE (nombre, correo, telefono) ON biblioteca.lector TO biblioteca_bibliotecario;

GRANT SELECT ON
  biblioteca.reporte_top_libros,
  biblioteca.reporte_lectores_que_mas_leen,
  biblioteca.reporte_morosos,
  biblioteca.reporte_avisos_mora
TO biblioteca_auditor;

ALTER DEFAULT PRIVILEGES IN SCHEMA biblioteca REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE biblioteca_fn_owner IN SCHEMA biblioteca REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;

-- =====================================================================
-- Ejemplares y catálogos de libros (bibliotecario)
-- =====================================================================
-- El dueño de funciones inserta ejemplares; el bibliotecario ya no necesita
-- INSERT directo sobre unidad (toda alta pasa por la función).
GRANT INSERT (codigo_unit, codigo_libro) ON biblioteca.unidad TO biblioteca_fn_owner;
REVOKE INSERT (codigo_unit, codigo_libro) ON biblioteca.unidad FROM biblioteca_bibliotecario;
GRANT SELECT ON biblioteca.editorial, biblioteca.genero TO biblioteca_bibliotecario;

CREATE OR REPLACE FUNCTION biblioteca.agregar_ejemplares(p_codigo_libro integer, p_cantidad integer)
RETURNS SETOF varchar
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = biblioteca, pg_temp
AS $function$
DECLARE
  v_activo boolean;
  v_ultimo integer;
  v_codigo varchar;
  i integer;
BEGIN
  IF p_cantidad IS NULL OR p_cantidad < 1 OR p_cantidad > 100 THEN
    RAISE EXCEPTION 'La cantidad de ejemplares debe estar entre 1 y 100'
      USING ERRCODE = '22023';
  END IF;

  SELECT l.activo INTO v_activo
    FROM biblioteca.libro AS l
   WHERE l.codigo = p_codigo_libro;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'El libro % no existe', p_codigo_libro USING ERRCODE = 'BP008';
  END IF;
  IF NOT v_activo THEN
    RAISE EXCEPTION 'El libro % está inactivo', p_codigo_libro USING ERRCODE = 'BP007';
  END IF;

  -- Serializa la numeración de ejemplares de un mismo libro
  PERFORM pg_advisory_xact_lock(hashtext('biblioteca.ejemplares:' || p_codigo_libro));

  SELECT COALESCE(MAX(split_part(u.codigo_unit, '-', 3)::integer), 0) INTO v_ultimo
    FROM biblioteca.unidad AS u
   WHERE u.codigo_libro = p_codigo_libro;

  FOR i IN 1..p_cantidad LOOP
    v_codigo := format('U-%s-%s',
      CASE WHEN length(p_codigo_libro::text) < 3
           THEN lpad(p_codigo_libro::text, 3, '0')
           ELSE p_codigo_libro::text END,
      v_ultimo + i);
    INSERT INTO biblioteca.unidad (codigo_unit, codigo_libro)
    VALUES (v_codigo, p_codigo_libro);
    RETURN NEXT v_codigo;
  END LOOP;
END
$function$;

ALTER FUNCTION biblioteca.agregar_ejemplares(integer, integer) OWNER TO biblioteca_fn_owner;
REVOKE EXECUTE ON FUNCTION biblioteca.agregar_ejemplares(integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION biblioteca.agregar_ejemplares(integer, integer) TO biblioteca_bibliotecario;