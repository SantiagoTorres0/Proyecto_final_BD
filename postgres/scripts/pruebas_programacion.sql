-- =============================================================================
-- pruebas-programacion.sql — Pruebas de los triggers del Hito 4
-- =============================================================================
-- Triggers probados (ambos sobre biblioteca.prestamo):
--   * trg_bloquear_prestamo_moroso  (03_trigger_mora.sql)            -> B2
--   * trg_validar_prestamo          (04_trigger_validar_prestamo.sql) -> A1, B1, B2, B5
--
-- Cada trigger tiene al menos una prueba que PASA (la operación se permite) y
-- una que FALLA (la operación es bloqueada con un error). Para cada prueba se
-- declara el resultado esperado y al final se compara con el obtenido.
--
-- Cómo correrlo (después de 01, las cargas, 03 y 04):
--     psql -d <base> -f pruebas-programacion.sql
--
-- La base NO queda modificada: cada prueba corre en una subtransacción que se
-- deshace siempre, tenga éxito o no (incluidas las instrucciones de preparación
-- y el DISABLE TRIGGER de la prueba 4.x). Los datos de partida (lectores libres,
-- unidades disponibles, bibliotecario) se toman de los datos reales ya cargados.
-- Requiere ser dueño de la tabla prestamo (por el DISABLE TRIGGER de 4.1 y 4.2).
--
-- Códigos de error esperados:
--   P0001  mora (trg_bloquear_prestamo_moroso)
--   BP001  unidad ya prestada (A1)     BP002  límite de 3 activos (B1)
--   BP003  lector en mora (B2)         BP004  fecha futura (B5)
-- =============================================================================
 
SET search_path TO biblioteca;
 
-- -----------------------------------------------------------------------------
-- 0. Precondiciones: los dos triggers deben existir y estar activos
-- -----------------------------------------------------------------------------
DO $$
DECLARE v_t text;
BEGIN
  FOREACH v_t IN ARRAY ARRAY['trg_bloquear_prestamo_moroso', 'trg_validar_prestamo'] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_trigger
                    WHERE tgname = v_t AND tgrelid = 'biblioteca.prestamo'::regclass
                      AND tgenabled = 'O') THEN
      RAISE EXCEPTION 'Falta el trigger % (o está desactivado). Ejecute 03_trigger_mora.sql y 04_trigger_validar_prestamo.sql primero.', v_t;
    END IF;
  END LOOP;
END $$;
 
-- -----------------------------------------------------------------------------
-- 1. Datos de partida tomados de la base (lectores sin préstamos abiertos,
--    unidades disponibles y un bibliotecario)
-- -----------------------------------------------------------------------------
CREATE TEMP TABLE pd AS
WITH lib AS (
  SELECT l.documento, row_number() OVER (ORDER BY l.documento) AS n
    FROM lector l
   WHERE NOT EXISTS (SELECT 1 FROM prestamo p
                      WHERE p.id_lector = l.documento AND p.fecha_devolucion IS NULL)
), uni AS (
  SELECT codigo_unit, row_number() OVER (ORDER BY codigo_unit) AS n
    FROM v_unidad WHERE disponibilidad
)
SELECT (SELECT documento   FROM lib WHERE n = 1) AS lector_a,
       (SELECT documento   FROM lib WHERE n = 2) AS lector_b,
       (SELECT codigo_unit FROM uni WHERE n = 1) AS u1,
       (SELECT codigo_unit FROM uni WHERE n = 2) AS u2,
       (SELECT codigo_unit FROM uni WHERE n = 3) AS u3,
       (SELECT codigo_unit FROM uni WHERE n = 4) AS u4,
       (SELECT min(id_empleado) FROM bibliotecario)         AS emp,
       (SELECT coalesce(max(id_prestamo), 0) FROM prestamo) AS id0,
       (SELECT count(*) FROM prestamo)                      AS n_prestamos;
 
SELECT lector_a, lector_b, u1, u2, u3, u4, emp, id0 AS ultimo_id_prestamo FROM pd;
 
-- -----------------------------------------------------------------------------
-- 2. Infraestructura: tabla de resultados y función que ejecuta una prueba
-- -----------------------------------------------------------------------------
CREATE TEMP TABLE resultados (
  orden integer GENERATED ALWAYS AS IDENTITY,
  prueba text, trigger_probado text, caso text,
  esperado text, obtenido text, mensaje text, veredicto text
);
 
-- p_esperado: 'PERMITIDO' o el SQLSTATE con el que debe ser bloqueada.
-- p_setup   : instrucciones de preparación (puede ser NULL).
-- p_accion  : la instrucción que dispara el trigger.
CREATE FUNCTION pg_temp.probar(p_prueba text, p_trigger text, p_caso text,
                               p_esperado text, p_setup text, p_accion text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  v_fase text := 'preparación';
  v_obt  text;
  v_msg  text;
  v_esp  text := CASE WHEN p_esperado = 'PERMITIDO' THEN 'PERMITIDO'
                      ELSE 'BLOQUEADO (' || p_esperado || ')' END;
BEGIN
  BEGIN
    IF p_setup IS NOT NULL THEN EXECUTE p_setup; END IF;
    v_fase := 'acción';
    EXECUTE p_accion;
    v_obt := 'PERMITIDO';
    RAISE EXCEPTION 'deshacer la prueba' USING ERRCODE = 'BT999';   -- siempre deshace
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE <> 'BT999' THEN
      v_obt := CASE WHEN v_fase = 'preparación' THEN 'ERROR EN PREPARACIÓN (' || SQLSTATE || ')'
                    ELSE 'BLOQUEADO (' || SQLSTATE || ')' END;
      v_msg := SQLERRM;
    END IF;
  END;
  INSERT INTO pg_temp.resultados (prueba, trigger_probado, caso, esperado, obtenido, mensaje, veredicto)
  VALUES (p_prueba, p_trigger, p_caso, v_esp, v_obt, v_msg,
          CASE WHEN v_obt = v_esp THEN 'OK' ELSE 'FALLO' END);
END $$;
 
-- Las pruebas devuelven filas vacías de la función: se ocultan; el reporte está al final.
 
-- -----------------------------------------------------------------------------
-- 3. PRUEBAS · trg_bloquear_prestamo_moroso  (B2)
-- -----------------------------------------------------------------------------
-- 1.1 PASA: lector sin préstamos en mora
SELECT pg_temp.probar('1.1', 'trg_bloquear_prestamo_moroso',
  'Lector sin mora pide un préstamo',
  'PERMITIDO', NULL,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd$a$);
 
-- 1.2 FALLA: lector con un préstamo abierto de hace 30 días (plazo = 14)
SELECT pg_temp.probar('1.2', 'trg_bloquear_prestamo_moroso',
  'Lector con préstamo vencido (30 días) pide otro',
  'P0001',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 30, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd$a$);
 
-- 1.3 PASA: el lector devolvió el préstamo vencido ("se puso al día")
SELECT pg_temp.probar('1.3', 'trg_bloquear_prestamo_moroso',
  'Lector devuelve el préstamo vencido y pide otro',
  'PERMITIDO',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 30, lector_a, u1, emp FROM pg_temp.pd;
     UPDATE prestamo SET fecha_devolucion = CURRENT_DATE
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd$a$);
 
-- -----------------------------------------------------------------------------
-- 4. PRUEBAS · trg_validar_prestamo · A1: una sola vez abierta cada unidad
-- -----------------------------------------------------------------------------
-- 2.1 PASA: unidad disponible
SELECT pg_temp.probar('2.1', 'trg_validar_prestamo (A1)',
  'Prestar una unidad disponible',
  'PERMITIDO', NULL,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd$a$);
 
-- 2.2 FALLA: la unidad u1 ya está prestada a lector_a y la pide lector_b
SELECT pg_temp.probar('2.2', 'trg_validar_prestamo (A1)',
  'Prestar una unidad que ya tiene un préstamo abierto',
  'BP001',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_b, u1, emp FROM pg_temp.pd$a$);
 
-- 2.3 PASA: la unidad fue devuelta, así que puede prestarse de nuevo
SELECT pg_temp.probar('2.3', 'trg_validar_prestamo (A1)',
  'Prestar una unidad que ya fue devuelta',
  'PERMITIDO',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 5, lector_a, u1, emp FROM pg_temp.pd;
     UPDATE prestamo SET fecha_devolucion = CURRENT_DATE
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_b, u1, emp FROM pg_temp.pd$a$);
 
-- 2.4 FALLA (UPDATE): reabrir un préstamo cerrado cuando su unidad ya se prestó otra vez
SELECT pg_temp.probar('2.4', 'trg_validar_prestamo (A1)',
  'Reabrir un préstamo cuya unidad ya está prestada de nuevo',
  'BP001',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 5, lector_a, u1, emp FROM pg_temp.pd;
     UPDATE prestamo SET fecha_devolucion = CURRENT_DATE
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd);
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_b, u1, emp FROM pg_temp.pd$s$,
  $a$UPDATE prestamo SET fecha_devolucion = NULL
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$a$);
 
-- -----------------------------------------------------------------------------
-- 5. PRUEBAS · trg_validar_prestamo · B1: máximo 3 préstamos activos
-- -----------------------------------------------------------------------------
-- 3.1 PASA: el lector ya tiene 2 abiertos y pide el 3.º
SELECT pg_temp.probar('3.1', 'trg_validar_prestamo (B1)',
  'Tercer préstamo activo (dentro del límite de 3)',
  'PERMITIDO',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+3, CURRENT_DATE, lector_a, u3, emp FROM pg_temp.pd$a$);
 
-- 3.2 FALLA: el lector ya tiene 3 abiertos y pide el 4.º
SELECT pg_temp.probar('3.2', 'trg_validar_prestamo (B1)',
  'Cuarto préstamo activo (supera el límite de 3)',
  'BP002',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+3, CURRENT_DATE, lector_a, u3, emp FROM pg_temp.pd$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+4, CURRENT_DATE, lector_a, u4, emp FROM pg_temp.pd$a$);
 
-- 3.3 PASA: con 3 abiertos devuelve uno y puede pedir otro
SELECT pg_temp.probar('3.3', 'trg_validar_prestamo (B1)',
  'Con 3 activos devuelve uno y pide otro',
  'PERMITIDO',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+3, CURRENT_DATE, lector_a, u3, emp FROM pg_temp.pd;
     UPDATE prestamo SET fecha_devolucion = CURRENT_DATE
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+4, CURRENT_DATE, lector_a, u4, emp FROM pg_temp.pd$a$);
 
-- -----------------------------------------------------------------------------
-- 6. PRUEBAS · trg_validar_prestamo · B2: lector en mora
--    (se desactiva trg_bloquear_prestamo_moroso dentro de la prueba para que
--     responda trg_validar_prestamo; el DISABLE se deshace junto con la prueba)
-- -----------------------------------------------------------------------------
-- 4.1 FALLA: lector con préstamo vencido
SELECT pg_temp.probar('4.1', 'trg_validar_prestamo (B2)',
  'Lector con préstamo vencido (30 días) pide otro',
  'BP003',
  $s$ALTER TABLE prestamo DISABLE TRIGGER trg_bloquear_prestamo_moroso;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 30, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd$a$);
 
-- 4.2 PASA: préstamo abierto pero vigente (hace 3 días, plazo = 14): no hay mora
SELECT pg_temp.probar('4.2', 'trg_validar_prestamo (B2)',
  'Lector con préstamo vigente (no vencido) pide otro',
  'PERMITIDO',
  $s$ALTER TABLE prestamo DISABLE TRIGGER trg_bloquear_prestamo_moroso;
     INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 3, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+2, CURRENT_DATE, lector_a, u2, emp FROM pg_temp.pd$a$);
 
-- -----------------------------------------------------------------------------
-- 7. PRUEBAS · trg_validar_prestamo · B5: fechas futuras
-- -----------------------------------------------------------------------------
-- 5.1 FALLA: fecha de préstamo de mañana
SELECT pg_temp.probar('5.1', 'trg_validar_prestamo (B5)',
  'Préstamo con fecha de mañana',
  'BP004', NULL,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE + 1, lector_a, u1, emp FROM pg_temp.pd$a$);
 
-- 5.2 FALLA (UPDATE): fecha de devolución de mañana
SELECT pg_temp.probar('5.2', 'trg_validar_prestamo (B5)',
  'Devolución con fecha de mañana',
  'BP004',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$UPDATE prestamo SET fecha_devolucion = CURRENT_DATE + 1
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$a$);
 
-- 5.3 PASA: préstamo con fecha pasada
SELECT pg_temp.probar('5.3', 'trg_validar_prestamo (B5)',
  'Préstamo con fecha de hace 3 días',
  'PERMITIDO', NULL,
  $a$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 3, lector_a, u1, emp FROM pg_temp.pd$a$);
 
-- 5.4 PASA (UPDATE): devolución registrada hoy
SELECT pg_temp.probar('5.4', 'trg_validar_prestamo (B5)',
  'Devolución con fecha de hoy',
  'PERMITIDO',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 3, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$UPDATE prestamo SET fecha_devolucion = CURRENT_DATE
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$a$);
 
-- -----------------------------------------------------------------------------
-- 8. PRUEBA · trg_validar_prestamo · mantenimiento de un préstamo ya vencido
--    (corregir un dato de un préstamo abierto no debe bloquearse por su propia mora)
-- -----------------------------------------------------------------------------
SELECT pg_temp.probar('6.1', 'trg_validar_prestamo (UPDATE)',
  'Corregir fecha_prestamo de un préstamo abierto y vencido',
  'PERMITIDO',
  $s$INSERT INTO prestamo (id_prestamo, fecha_prestamo, id_lector, codigo, id_empleado)
     SELECT id0+1, CURRENT_DATE - 30, lector_a, u1, emp FROM pg_temp.pd$s$,
  $a$UPDATE prestamo SET fecha_prestamo = CURRENT_DATE - 31
      WHERE id_prestamo = (SELECT id0+1 FROM pg_temp.pd)$a$);
 
-- =============================================================================
-- 9. RESULTADOS
-- =============================================================================
SELECT prueba, trigger_probado AS trigger, caso, esperado, obtenido, veredicto
  FROM resultados ORDER BY orden;
 
SELECT prueba, mensaje FROM resultados WHERE mensaje IS NOT NULL ORDER BY orden;
 
SELECT split_part(trigger_probado, ' (', 1)                          AS trigger,
       count(*) FILTER (WHERE esperado = 'PERMITIDO')                AS pruebas_que_pasan,
       count(*) FILTER (WHERE esperado <> 'PERMITIDO')               AS pruebas_que_fallan,
       count(*) FILTER (WHERE veredicto = 'OK')                      AS resultado_ok,
       count(*)                                                      AS total
  FROM resultados GROUP BY 1 ORDER BY 1;
 
SELECT (SELECT count(*) FROM prestamo) = (SELECT n_prestamos FROM pd)      AS prestamos_intactos,
       (SELECT count(*) FROM pg_trigger
         WHERE tgrelid = 'biblioteca.prestamo'::regclass
           AND tgname IN ('trg_bloquear_prestamo_moroso', 'trg_validar_prestamo')
           AND tgenabled = 'O') = 2                                        AS triggers_activos,
       (SELECT count(*) FROM resultados WHERE veredicto <> 'OK') = 0       AS todas_las_pruebas_ok;
