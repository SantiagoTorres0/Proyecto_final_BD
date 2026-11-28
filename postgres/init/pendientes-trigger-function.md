# Pendientes que requieren trigger o function

750006C Bases de Datos · Sistema de gestión de biblioteca · Esquema `biblioteca` (normalizado)

Este documento reúne dos listas:

- **Parte A:** pendientes de la normalización (Hito 3) que el esquema por sí solo no puede garantizar y que, para quedar completos, necesitan un trigger o una function.
- **Parte B:** reglas de negocio de la definición del proyecto (`definicion-proyecto-final.md`) que necesitan un trigger o una function para implementarse.

La Parte C recoge lo que **no** necesita trigger (para no confundirlo) y la Parte D, las decisiones de diseño que afectan a todos los triggers (en especial su interacción con la carga masiva).

Leyenda de mecanismos: **TR** = trigger (con su evento), **CT** = constraint trigger diferido (se comprueba al `COMMIT`), **FN** = function, **PR** = procedure (`CALL`).

## Parte A. Normalizaciones pendientes

Estas reglas existían de forma implícita en el modelo anterior y quedaron sin garantía en el esquema normalizado (ver `normalizacion.md`).

| ID | Pendiente | Origen en la normalización | Mecanismo | Qué debe validar |
|---|---|---|---|---|
| **A1** | Un solo préstamo abierto por unidad | §4.1. Al eliminar `unidad.disponibilidad` (dato derivado, R-DER) se perdió la garantía de no prestar dos veces la misma unidad. El índice único parcial no es viable porque `prestamo.csv` no trae `fecha_devolucion` y el índice rechazaría los préstamos históricos durante la carga | **TR** `BEFORE INSERT OR UPDATE OF codigo, fecha_devolucion` en `prestamo` | Si `NEW.fecha_devolucion IS NULL`, no debe existir otro préstamo abierto de `NEW.codigo` (excluyendo la propia fila). Debe bloquear la unidad (`SELECT ... FOR UPDATE` sobre `unidad`) para evitar condiciones de carrera |
| **A2** | Todo libro tiene al menos un autor | §3.6 y §4.4. Al extraer `autor` y crear `libro_autor` la participación obligatoria libro → autor ya no la impone una columna `NOT NULL`; una FK no puede exigir «al menos una fila» | **CT** `DEFERRABLE INITIALLY DEFERRED`: `AFTER INSERT` en `libro`; `AFTER DELETE OR UPDATE` en `libro_autor` | Al `COMMIT`, cada libro afectado tiene ≥ 1 fila en `libro_autor`. Debe ser diferido para que `libro` y `libro_autor` se inserten en la misma transacción (como hace la carga). La consulta 3 del §7 de `normalizacion.md` lo verifica a posteriori |
| **A3** | La cuenta es de un solo perfil y ese perfil coincide con su tabla hija | §3.1–3.3 (`cuenta_usuario` es padre de `lector` y `bibliotecario`). Nada impide que `lector.id_cuenta` apunte a una cuenta con `perfil = 'bibliotecario'`, ni que una cuenta de perfil `lector` no tenga fila en `lector` | **TR** `BEFORE INSERT OR UPDATE OF id_cuenta` en `lector` y en `bibliotecario`; **CT** diferido en `cuenta_usuario` | (a) `lector.id_cuenta` referencia una cuenta de perfil `lector`; `bibliotecario.id_cuenta`, una de perfil `bibliotecario`. (b) Toda cuenta de perfil `lector` o `bibliotecario` tiene su fila hija al `COMMIT` (diferido: la carga inserta cuenta y fila en la misma transacción). (c) No se puede cambiar `perfil` si la cuenta ya tiene fila hija |
| **A4** | Coherencia de `creado_por` con el perfil del creador | §4.5. `cuenta_usuario.creado_por` es una auto-FK a cualquier cuenta; el modelo no dice qué perfil puede crear qué perfil | **TR** `BEFORE INSERT OR UPDATE OF creado_por, perfil` en `cuenta_usuario` | Ver regla **B7** (misma validación, vista desde el negocio) |
| **A5** | Generación del código de unidad `U-LLL-N` | §3.7 y §4.2. Se eliminó la columna sustituta `codigo`; `codigo_unit` codifica el libro (LLL) y el número de ejemplar (N). El CHECK `unidad_libro_coincide` valida LLL, pero nada calcula N | **FN** `siguiente_codigo_unit(codigo_libro integer) RETURNS varchar` (y opcionalmente **TR** `BEFORE INSERT` en `unidad` que lo asigne si viene NULL) | Devuelve `'U-' \|\| lpad(codigo_libro::text, 3, '0') \|\| '-' \|\| (máximo N existente + 1)`, serializando por libro (bloqueo) para que dos altas simultáneas no calculen el mismo N. Solo aplica al alta por la API; la carga CSV ya trae el código |

## Parte B. Reglas de negocio que requieren trigger o function

Las reglas con fuente §3.2 son valores por defecto editables por el equipo (siempre que se documenten y justifiquen); por eso se recomienda leer sus parámetros desde functions (ver **B9**) en lugar de escribirlos fijos en cada trigger.

| ID | Regla de negocio | Fuente | Mecanismo | Qué debe validar / hacer |
|---|---|---|---|---|
| **B1** | Un lector tiene como máximo **3 préstamos activos** simultáneos | §3.2 | **TR** `BEFORE INSERT` en `prestamo` | Cuenta los préstamos abiertos del lector; si ya son ≥ límite, lanza excepción. Bloquea la fila del lector (`FOR UPDATE`) para que dos préstamos simultáneos no superen el límite |
| **B2** | Un lector con **al menos un préstamo en mora no puede pedir nuevos préstamos** hasta ponerse al día | §3.2 y ejemplo del Hito 4 | **TR** `BEFORE INSERT` en `prestamo` (misma función que B1 y A1) | Si el lector tiene filas en `v_prestamo_en_mora`, lanza excepción indicando los días de mora. Mora = abierto y `fecha_prestamo + plazo < CURRENT_DATE` |
| **B3** | **Registrar un préstamo** respetando las reglas de §3.2 | §3.1 (4) y §3.2 | **PR** `registrar_prestamo(documento bigint, codigo_unit varchar)` | Verifica que lector y unidad existan, fija `fecha_prestamo = CURRENT_DATE`, toma `id_empleado` del bibliotecario autenticado (§3.2: lo registra el bibliotecario) y hace el `INSERT`, que dispara A1, B1 y B2. Devuelve el `id_prestamo` y la fecha esperada de devolución |
| **B4** | **Registrar una devolución** completa con sus efectos | §3.1 (5) y Hito 4 | **PR** `registrar_devolucion(id_prestamo integer)` | Verifica que el préstamo exista y esté abierto, fija `fecha_devolucion = CURRENT_DATE` y devuelve si hubo mora (`dias_mora`). Con el esquema normalizado, «actualizar disponibilidad y estado de mora» ocurre solo: ambos se derivan de `fecha_devolucion` (vista `v_unidad`) |
| **B5** | No se aceptan **fechas futuras** en préstamos ni devoluciones | Implícita en §3.2; ya aplicada por `S14-carga-devoluciones.sql` | **TR** `BEFORE INSERT OR UPDATE` en `prestamo` | `fecha_prestamo <= CURRENT_DATE` y `fecha_devolucion <= CURRENT_DATE`. No puede ser un `CHECK`: `CURRENT_DATE` no es inmutable y un CHECK con ella se rompe al restaurar o recargar datos históricos. (El CHECK `fecha_devolucion >= fecha_prestamo` ya existe) |
| **B6** | **Baja/inactivación** de libros, lectores y cuentas sin perder el historial | §3.1 (1, 2, 3) | **TR** `BEFORE UPDATE OF activo` en `libro`, `unidad`, `lector`, `cuenta_usuario` | No se desactiva un libro/unidad con préstamo abierto ni un lector con préstamos abiertos; al desactivar un lector o bibliotecario se desactiva su cuenta. **Prerrequisito:** el esquema todavía no tiene columnas `activo` (ver `normalizacion.md` §8) |
| **B7** | **Quién crea qué cuenta** | §3.1 (3) y §4 | **TR** `BEFORE INSERT OR UPDATE OF creado_por, perfil` en `cuenta_usuario` (es también A4) | Cuenta de perfil `lector` ⇒ creador de perfil `bibliotecario`; cuenta `bibliotecario` o `auditor` ⇒ creador `administrador`; `administrador` ⇒ solo cuentas semilla (`creado_por` NULL). `creado_por` NULL solo se admite en datos semilla; las cargas masivas deben informar la cuenta que las ejecuta |
| **B8** | **Contraseñas con hash**, nunca en texto plano | §6.2 y Hito 5 | **Opción 1 (API):** bcrypt en Node.js + `CHECK` de formato. **Opción 2 (BD):** **TR** `BEFORE INSERT OR UPDATE OF login_contrasena` con `pgcrypto` (`crypt(..., gen_salt('bf'))`) y **FN** `verificar_login(login, contrasena)` | Si se elige la BD: el trigger aplica el hash si el valor no tiene ya formato bcrypt, y la function compara con `crypt()`. Si se elige la API, no hay trigger. En ambos casos las cargas de lectores y bibliotecarios deben dejar de insertar `'123456'` en texto plano |
| **B9** | **Parámetros editables** de las reglas por defecto (plazo y límite) | §3.2 (reglas ajustables por el equipo) | **FN** `plazo_prestamo_dias()` (ya existe, devuelve 14) y **FN** `limite_prestamos_activos()` (por crear, devuelve 3) | Los triggers B1/B2 y las vistas leen estos valores de las functions: cambiar una regla es cambiar una sola function. Alternativa: tabla `configuracion` leída por las functions |
| **B10** | **Reportes** como functions, para dar a cada rol solo `EXECUTE` | §3.1 (6) y §6.2 | **FN** (opcional): `reporte_libros_mas_prestados(n integer)`, `reporte_lectores_que_mas_leen()`, `reporte_morosos()`, `reporte_notificaciones_mora()` | Las consultas ya existen como SQL. Envolverlas en functions `SECURITY DEFINER` permite que el rol Auditor ejecute los reportes sin recibir `SELECT` directo sobre las tablas (mínimo privilegio). Ni triggers ni functions son obligatorios aquí: la alternativa es otorgar `SELECT` sobre vistas |

## Parte C. Reglas que NO necesitan trigger ni function

Se listan para evitar implementarlas de más.

| Regla | Fuente | Cómo se resuelve |
|---|---|---|
| Un préstamo está **en mora** cuando venció el plazo y no se devolvió | §3.2 | Vista `v_prestamo_en_mora`. Un trigger no puede marcar la mora «al vencer el plazo» (ejemplo del Hito 4), porque el paso del tiempo no es un evento de la base de datos; mantenerla almacenada exigiría un proceso programado. Por eso se calcula (ver `normalizacion.md` §5) |
| **Disponibilidad** de una unidad | §3.1 (5) | Vista `v_unidad` (calculada). La regla «disponible no puede estar en mora» se cumple por construcción |
| `codigo_unit` coherente con `codigo_libro` | §4.2 de la normalización | `CHECK` `unidad_libro_coincide` (ya existe) |
| `libro.codigo` coherente con `libro.isbn` (últimos 9 dígitos) | §3.5 de la normalización | `CHECK (codigo = right(isbn, 9)::integer)`: es una expresión inmutable sobre la misma fila; no requiere trigger |
| Fecha de devolución no anterior al préstamo | §3.2 | `CHECK` `prestamo_fechas_ok` (ya existe) |
| El lector «consulta su propio historial» pero no ve datos de otros | §4 | Políticas de seguridad por fila (RLS) o vistas filtradas por usuario; es del Hito 5, no un trigger |
| Auditor solo lectura; Administrador no opera libros ni préstamos; Bibliotecario no ve reportes agregados | §4 y §6.2 | `GRANT` / `REVOKE` sobre cuatro roles de PostgreSQL (Hito 5) |
| El lector no se autogestiona el préstamo | §3.2 | Privilegios del rol Lector (sin `INSERT` en `prestamo`); no hace falta validarlo en un trigger |
| Validación de filas mal formadas y duplicados en la carga CSV | §5 | Scripts `S14-carga-*.sql` (staging + reglas de rechazo) |

## Parte D. Decisiones de diseño comunes a todos los triggers

1. **Una sola función de validación de préstamos.** A1, B1, B2 y B5 se evalúan sobre el mismo evento (`INSERT` en `prestamo`); conviene implementarlos en una función `validar_prestamo()` con un solo trigger `BEFORE INSERT OR UPDATE`, y mensajes de error distintos por regla.
2. **Interacción con la carga masiva (crítico).** `prestamo.csv` inserta todos los préstamos como abiertos y `devoluciones.csv` los cierra después; con los triggers A1, B1 y B2 activos, la carga histórica sería rechazada (más de 3 préstamos abiertos por lector, misma unidad abierta varias veces, mora). Por eso:
   - Los triggers se crean en un script posterior a la carga (por ejemplo `03_reglas.sql`) y se nombran explícitamente (por ejemplo `trg_validar_prestamo`).
   - Las cargas masivas posteriores deben desactivarlos dentro de su transacción: `ALTER TABLE prestamo DISABLE TRIGGER trg_validar_prestamo;` … `ENABLE TRIGGER`. Requiere ser dueño de la tabla.
   - **No** usar `SET session_replication_role = replica` para esto: además de los triggers de usuario apaga las claves foráneas (se comprobó que acepta una fila con FK violada) y la carga dejaría de validar integridad referencial.
   - Alternativa más segura frente a abusos: que el trigger consulte un parámetro de sesión (`current_setting('biblioteca.carga_masiva', true)`) que solo el rol dueño pueda modificar; con una variable de sesión común, cualquier rol podría activarla.
3. **Concurrencia.** B1 y A1 comparan contra el estado actual: sin bloqueo, dos transacciones simultáneas pueden superar el límite o prestar la misma unidad. Bloquear la fila de `lector` (B1) y de `unidad` (A1) con `SELECT ... FOR UPDATE` dentro del trigger.
4. **Triggers diferidos para participación obligatoria.** A2 y A3(b) deben ser `CONSTRAINT TRIGGER ... DEFERRABLE INITIALLY DEFERRED`, porque las cargas insertan padre e hijo en la misma transacción y la regla solo es verdadera al final.
5. **Privilegios.** Las functions que escriben datos (`registrar_prestamo`, `registrar_devolucion`) se ejecutan con el rol Bibliotecario; si usan `SECURITY DEFINER`, fijar `SET search_path` en la function para evitar suplantación de objetos.
6. **Mensajes de error.** Usar `RAISE EXCEPTION` con un `ERRCODE` propio por regla (por ejemplo `P0001`…) para que la API pueda traducirlos a respuestas HTTP claras.

## Propuesta mínima para el Hito 4

La definición exige al menos un procedimiento y un trigger con propósito real de negocio, y una demo del disparo con datos reales del proyecto.

| Entregable | Elemento propuesto | Reglas que cubre |
|---|---|---|
| Trigger | `trg_validar_prestamo` (`BEFORE INSERT OR UPDATE` en `prestamo`) | A1, B1, B2, B5 |
| Procedimiento | `registrar_devolucion` | B4 |
| Procedimiento adicional (opcional) | `registrar_prestamo` | B3 |
| Demo | Intentar un 4.º préstamo, un préstamo a un lector moroso y un préstamo de una unidad ya prestada; mostrar el error de cada uno y luego una devolución exitosa | — |

El resto (A2, A3, A5, B6–B10) puede quedar para el Hito 5 o para después, según el tiempo del equipo; A2 y A3 son las más importantes para cerrar la integridad del modelo normalizado.
