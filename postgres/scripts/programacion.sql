-- =============================================================================
-- programacion.sql — Hito 4: triggers de préstamos (versión para pgAdmin)
-- =============================================================================
-- Contenido:
--   1. trg_bloquear_prestamo_moroso (de 03_trigger_mora.sql): impide prestar
--      a un lector con un préstamo en mora.
--   2. trg_validar_prestamo (de 04_trigger_validar_prestamo.sql): valida
--      A1 (unidad libre), B1 (máx. 3 activos), B2 (sin mora) y B5 (sin fechas futuras).
--
-- Ejecutar sobre la base "curso" después de 01 y de las cargas S14-*,
-- y ANTES de pruebas-pgadmin.sql.
-- Es idempotente: se puede volver a ejecutar (CREATE OR REPLACE / DROP TRIGGER IF EXISTS).
-- La demo de 03 no está aquí: va en 03_demo_mora_pgadmin.sql.
-- =============================================================================

SET search_path TO biblioteca;

-- =============================================================================
-- 03_trigger_mora.sql — Hito 4: trigger "no prestar a un lector en mora"
-- =============================================================================
-- Regla de negocio (definición §3.2 y ejemplo del Hito 4):
--   "Un lector con al menos un préstamo en mora no puede solicitar nuevos
--    préstamos hasta ponerse al día."
--
-- Orden de ejecución:
--   01_esquema.sql -> 02_staging.sql -> cargas S14-* (libros, lectores,
--   bibliotecarios, unidades, devoluciones, préstamos) -> 03_trigger_mora.sql
--
-- IMPORTANTE: este script se ejecuta DESPUÉS de las cargas. prestamo.csv inserta
-- préstamos históricos y, con el trigger activo, los de lectores con mora serían
-- rechazados. Para una carga masiva posterior, desactivar el trigger dentro de
-- la transacción de la carga (necesita ser dueño de la tabla):
--   ALTER TABLE biblioteca.prestamo DISABLE TRIGGER trg_bloquear_prestamo_moroso;
--   ... carga ...
--   ALTER TABLE biblioteca.prestamo ENABLE TRIGGER trg_bloquear_prestamo_moroso;
-- =============================================================================

-- si algo falla, psql se detiene (no sigue a medias)

-- -----------------------------------------------------------------------------
-- 1. La FUNCIÓN del trigger: contiene la lógica de la regla
-- -----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_bloquear_prestamo_moroso ON biblioteca.prestamo;
DROP FUNCTION IF EXISTS biblioteca.bloquear_prestamo_moroso();
CREATE OR REPLACE FUNCTION bloquear_prestamo_moroso()   -- crea (o reemplaza) la función; no recibe parámetros
RETURNS trigger                                         -- las funciones de trigger siempre devuelven el tipo "trigger"
LANGUAGE plpgsql                                        -- escrita en PL/pgSQL, el lenguaje procedural de PostgreSQL
SET search_path = biblioteca                            -- al ejecutarse, siempre busca las tablas/vistas en biblioteca
AS $$                                                   -- inicio del cuerpo de la función (va entre dos signos de dólar)
DECLARE                                                 -- sección donde se declaran las variables locales
  v_dias integer;                                       -- guardará los días de mora del lector (NULL si no hay mora)
BEGIN                                                   -- inicio del bloque de instrucciones
  SELECT max(m.dias_mora)                               -- toma el mayor número de días de mora entre sus préstamos vencidos
    INTO v_dias                                         -- y lo guarda en la variable v_dias
    FROM v_prestamo_en_mora m                           -- la vista que lista los préstamos abiertos con plazo vencido
   WHERE m.id_lector = NEW.id_lector;                   -- solo los del lector que intenta pedir el préstamo (NEW = fila nueva)

  IF v_dias IS NOT NULL THEN                            -- si v_dias tiene valor, el lector tiene al menos un préstamo en mora
    RAISE EXCEPTION                                     -- lanza un error: esto CANCELA el INSERT del préstamo
      'El lector % tiene un préstamo en mora (% días). Debe ponerse al día antes de pedir otro.',  -- mensaje; cada % se reemplaza por un valor
      NEW.id_lector,                                    -- primer %: documento del lector
      v_dias;                                           -- segundo %: días de mora
  END IF;                                               -- fin del IF

  RETURN NEW;                                           -- sin mora: devuelve la fila tal cual y el INSERT continúa
END;                                                    -- fin del bloque de instrucciones
$$;                                                     -- fin del cuerpo de la función

-- -----------------------------------------------------------------------------
-- 2. El TRIGGER: conecta la función con la tabla prestamo
-- -----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_bloquear_prestamo_moroso ON prestamo;  -- si ya existía, lo borra (así el script se puede re-ejecutar)

CREATE TRIGGER trg_bloquear_prestamo_moroso             -- crea el trigger con este nombre
BEFORE INSERT ON prestamo                               -- se dispara ANTES de cada INSERT en prestamo (puede cancelarlo)
FOR EACH ROW                                            -- una vez por cada fila que se inserte
EXECUTE FUNCTION bloquear_prestamo_moroso();            -- y ejecuta la función de arriba

COMMENT ON TRIGGER trg_bloquear_prestamo_moroso ON prestamo
  IS 'Hito 4: impide registrar un préstamo si el lector tiene un préstamo en mora (definición §3.2).';  -- documentación visible con \d+

-- =============================================================================

-- =============================================================================
-- 04_trigger_validar_prestamo.sql — Hito 4: trigger trg_validar_prestamo
-- =============================================================================
-- Trigger propuesto en pendientes-trigger-function.md ("Propuesta para el Hito 4").
-- Una sola función de validación para los préstamos que cubre cuatro reglas:
--
--   A1  Una unidad solo puede tener UN préstamo abierto a la vez.
--   B1  Un lector puede tener como máximo 3 préstamos activos (parametrizable).
--   B2  Un lector con un préstamo en mora no puede pedir otro.
--   B5  No se aceptan fechas futuras (ni de préstamo ni de devolución).
--
-- Cada regla lanza su propio error con un SQLSTATE propio, para que la API (o
-- las pruebas) puedan distinguirlas:
--
--   BP001  A1  unidad ya prestada
--   BP002  B1  límite de préstamos activos superado
--   BP003  B2  lector en mora
--   BP004  B5  fecha futura
--
-- Orden de ejecución:
--   01_esquema.sql -> 02_staging.sql -> cargas S14-* -> 03_trigger_mora.sql
--   -> 04_trigger_validar_prestamo.sql
--
-- IMPORTANTE: igual que 03_trigger_mora.sql, este script se ejecuta DESPUÉS de
-- las cargas. prestamo.csv inserta todos los préstamos como abiertos y
-- devoluciones.csv los cierra después, así que con el trigger activo la carga
-- histórica sería rechazada. Para una carga masiva posterior, desactivar los
-- triggers dentro de la transacción de la carga (necesita ser dueño de la tabla):
--   ALTER TABLE biblioteca.prestamo DISABLE TRIGGER trg_validar_prestamo;
--   ALTER TABLE biblioteca.prestamo DISABLE TRIGGER trg_bloquear_prestamo_moroso;
--   ... carga ...
--   ALTER TABLE biblioteca.prestamo ENABLE TRIGGER trg_validar_prestamo;
--   ALTER TABLE biblioteca.prestamo ENABLE TRIGGER trg_bloquear_prestamo_moroso;
-- NO usar SET session_replication_role = replica: apaga también las FK.
--
-- Nota: B2 ya la aplica trg_bloquear_prestamo_moroso (03_trigger_mora.sql).
-- Se repite aquí porque la propuesta pide una única función que cubra A1, B1,
-- B2 y B5. Al ser ambos BEFORE INSERT, el de 03 se dispara primero (orden
-- alfabético) y es el que responde cuando hay mora en un INSERT. Si el equipo
-- decide dejar solo uno, basta con borrar el otro:
--   DROP TRIGGER trg_bloquear_prestamo_moroso ON biblioteca.prestamo;
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0. Parámetro editable (B9): máximo de préstamos activos por lector (§3.2)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION limite_prestamos_activos() RETURNS integer
LANGUAGE sql IMMUTABLE AS $$ SELECT 3 $$;

COMMENT ON FUNCTION limite_prestamos_activos()
  IS 'Máximo de préstamos activos simultáneos por lector (definición §3.2). Cambiar la regla = cambiar esta función.';

-- -----------------------------------------------------------------------------
-- 1. La FUNCIÓN del trigger
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION validar_prestamo()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = biblioteca
AS $$
DECLARE
  v_dias          integer;
  v_activos       integer;
  v_lector_activo boolean;
  v_libro_activo  boolean;
BEGIN
  -- B5 (BP004): sin fechas futuras
  IF NEW.fecha_prestamo > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de préstamo (%) no puede ser futura.', NEW.fecha_prestamo
      USING ERRCODE = 'BP004';
  END IF;

  IF NEW.fecha_devolucion IS NOT NULL AND NEW.fecha_devolucion > CURRENT_DATE THEN
    RAISE EXCEPTION 'La fecha de devolución (%) no puede ser futura.', NEW.fecha_devolucion
      USING ERRCODE = 'BP004';
  END IF;

  -- Un préstamo cerrado no ocupa unidad ni cupo
  IF NEW.fecha_devolucion IS NOT NULL THEN
    RETURN NEW;
  END IF;

  -- Un UPDATE que no cambia lector ni unidad no tiene nada nuevo que validar
  IF TG_OP = 'UPDATE'
     AND OLD.fecha_devolucion IS NULL
     AND OLD.id_lector = NEW.id_lector
     AND OLD.codigo    = NEW.codigo THEN
    RETURN NEW;
  END IF;

  -- BP006: lector inactivo
  SELECT l.activo INTO v_lector_activo
    FROM lector AS l
   WHERE l.documento = NEW.id_lector;

  IF NOT COALESCE(v_lector_activo, false) THEN
    RAISE EXCEPTION 'El lector % está inactivo.', NEW.id_lector
      USING ERRCODE = 'BP006';
  END IF;

  -- BP007: libro inactivo
  SELECT b.activo INTO v_libro_activo
    FROM unidad AS u
    JOIN libro  AS b ON b.codigo = u.codigo_libro
   WHERE u.codigo_unit = NEW.codigo;

  IF NOT COALESCE(v_libro_activo, false) THEN
    RAISE EXCEPTION 'El libro de la unidad % está inactivo.', NEW.codigo
      USING ERRCODE = 'BP007';
  END IF;

  -- A1 (BP001): bloqueo por unidad con advisory lock
  PERFORM pg_advisory_xact_lock(hashtext('biblioteca.unidad:' || NEW.codigo)::bigint);

  IF EXISTS (SELECT 1 FROM prestamo AS p
              WHERE p.codigo = NEW.codigo
                AND p.fecha_devolucion IS NULL
                AND p.id_prestamo <> NEW.id_prestamo) THEN
    RAISE EXCEPTION 'La unidad % ya tiene un préstamo abierto.', NEW.codigo
      USING ERRCODE = 'BP001';
  END IF;

  -- Bloqueo por lector para que B1 no se rompa con préstamos simultáneos
  PERFORM pg_advisory_xact_lock(hashtext('biblioteca.lector:' || NEW.id_lector::text)::bigint);

  -- B2 (BP003): lector con préstamo en mora
  SELECT max(m.dias_mora) INTO v_dias
    FROM v_prestamo_en_mora AS m
   WHERE m.id_lector   = NEW.id_lector
     AND m.id_prestamo <> NEW.id_prestamo;

  IF v_dias IS NOT NULL THEN
    RAISE EXCEPTION 'El lector % tiene un préstamo en mora (% días).', NEW.id_lector, v_dias
      USING ERRCODE = 'BP003';
  END IF;

  -- B1 (BP002): máximo de préstamos activos
  SELECT count(*) INTO v_activos
    FROM prestamo AS p
   WHERE p.id_lector        = NEW.id_lector
     AND p.fecha_devolucion IS NULL
     AND p.id_prestamo     <> NEW.id_prestamo;

  IF v_activos >= limite_prestamos_activos() THEN
    RAISE EXCEPTION 'El lector % ya tiene % préstamos activos (máximo %).',
      NEW.id_lector, v_activos, limite_prestamos_activos()
      USING ERRCODE = 'BP002';
  END IF;

  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. El TRIGGER
-- -----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_validar_prestamo ON prestamo;

CREATE TRIGGER trg_validar_prestamo
BEFORE INSERT OR UPDATE OF fecha_prestamo, fecha_devolucion, id_lector, codigo ON prestamo
FOR EACH ROW
EXECUTE FUNCTION validar_prestamo();

COMMENT ON TRIGGER trg_validar_prestamo ON prestamo
  IS 'Hito 4: valida un préstamo antes de guardarlo (A1 unidad libre, B1 máx. 3 activos, B2 sin mora, B5 sin fechas futuras).';

-- Índice de apoyo: un ejemplar solo puede tener un préstamo abierto.
-- Va aquí y no en 01, porque en la carga todos los préstamos entran abiertos.
CREATE UNIQUE INDEX IF NOT EXISTS prestamo_una_unidad_abierta
    ON biblioteca.prestamo (codigo) WHERE fecha_devolucion IS NULL;

-- El trigger corre como biblioteca_fn_owner y necesita llamar a esta función.
-- Requiere que roles.sql ya haya creado el rol.
REVOKE EXECUTE ON FUNCTION biblioteca.limite_prestamos_activos() FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION biblioteca.limite_prestamos_activos() TO biblioteca_fn_owner;
