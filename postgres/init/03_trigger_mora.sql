-- =============================================================================
-- 03_trigger_mora.sql — Hito 4: trigger "no prestar a un lector en mora"
-- =============================================================================
-- Regla de negocio (definición §3.2 y ejemplo del Hito 4):
--   "Un lector con al menos un préstamo en mora no puede solicitar nuevos
--    préstamos hasta ponerse al día."
--
-- Orden de ejecución:
--   01_esquema.sql -> 02_staging.sql -> cargas S14-* (libros, lectores,
--   bibliotecarios, unidades, préstamos, devoluciones) -> 03_trigger_mora.sql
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
\set ON_ERROR_STOP on
SET search_path TO biblioteca;                          -- trabajar en el esquema biblioteca

-- -----------------------------------------------------------------------------
-- 1. La FUNCIÓN del trigger: contiene la lógica de la regla
-- -----------------------------------------------------------------------------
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
-- DEMO (para el video/pantallazos del Hito 4). Usa datos reales ya cargados.
-- Cada caso va en su propia transacción que termina en ROLLBACK, así la demo
-- no deja préstamos nuevos en la base.
-- =============================================================================

\echo
\echo '== Lectores con mora (los que el trigger debe bloquear) =='
SELECT id_lector, id_prestamo, codigo AS unidad, dias_mora   -- muestra los morosos actuales
  FROM v_prestamo_en_mora                                    -- tomados de la vista de mora
 ORDER BY dias_mora DESC;                                    -- el más atrasado primero

\echo
\echo '== Caso 1: prestar a un lector MOROSO (debe ser BLOQUEADO) =='
BEGIN;                                                       -- abre la transacción de la demo
DO $$                                                        -- bloque anónimo para poder capturar el error sin detener el script
DECLARE
  v_lector   bigint  := (SELECT id_lector FROM v_prestamo_en_mora LIMIT 1);          -- un lector moroso
  v_unidad   varchar := (SELECT codigo_unit FROM v_unidad WHERE disponibilidad LIMIT 1);  -- una unidad disponible
  v_empleado integer := (SELECT min(id_empleado) FROM bibliotecario);                -- un bibliotecario cualquiera
  v_id       integer := (SELECT coalesce(max(id_prestamo), 0) + 1 FROM prestamo);    -- siguiente id de préstamo
BEGIN
  INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
  VALUES (v_id, CURRENT_DATE, v_lector, v_unidad, v_empleado);                       -- intento de préstamo (aquí dispara el trigger)
  RAISE NOTICE 'ERROR DE LA DEMO: el préstamo se permitió y no debía.';              -- solo se ve si el trigger NO bloqueó
EXCEPTION WHEN raise_exception THEN                          -- si el trigger lanzó su excepción...
  RAISE NOTICE 'BLOQUEADO correctamente: %', SQLERRM;        -- ...mostramos el mensaje del trigger
END $$;
ROLLBACK;                                                    -- deshace todo lo de este caso

\echo
\echo '== Caso 2: prestar a un lector SIN mora (debe ser PERMITIDO) =='
BEGIN;                                                       -- abre la transacción de la demo
DO $$
DECLARE
  v_lector   bigint  := (SELECT documento FROM lector
                          WHERE documento NOT IN (SELECT id_lector FROM v_prestamo_en_mora)
                          LIMIT 1);                                                  -- un lector que no está en la lista de morosos
  v_unidad   varchar := (SELECT codigo_unit FROM v_unidad WHERE disponibilidad LIMIT 1);
  v_empleado integer := (SELECT min(id_empleado) FROM bibliotecario);
  v_id       integer := (SELECT coalesce(max(id_prestamo), 0) + 1 FROM prestamo);
BEGIN
  INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
  VALUES (v_id, CURRENT_DATE, v_lector, v_unidad, v_empleado);                       -- el trigger no encuentra mora y deja pasar
  RAISE NOTICE 'PERMITIDO correctamente: préstamo % registrado para el lector %.', v_id, v_lector;
END $$;
ROLLBACK;                                                    -- deshace el préstamo de prueba
