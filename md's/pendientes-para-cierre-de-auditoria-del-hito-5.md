# Pendientes para el cierre de auditoría del Hito 5

> **Documento histórico / supersedido parcialmente.** La lista vigente y
> priorizada está en [`pendientes.md`](./pendientes.md). Este archivo conserva
> el análisis de cierre original y debe contrastarse con el estado actual:
> la baja lógica de libros, lectores y cuentas ya está implementada en código
> SQL/REST, pero sus pruebas finales siguen pendientes.

## 1. Objetivo

Este documento reúne únicamente las acciones necesarias para cumplir y cerrar
la auditoría del Hito 5: roles de PostgreSQL, seguridad, API REST, login y
documentación OpenAPI. No incluye requisitos ni pendientes del Hito 6.

La definición vigente se encuentra en
[`definicion-proyecto-final.md`](./definicion-proyecto-final.md), especialmente
las secciones 3.1, 4, 6.2, 6.3, 6.4 y 9.

## 2. Estado actual validado

### Cumplido

- PostgreSQL 16 corre en Docker y el esquema `biblioteca` se inicializa sin
  errores.
- Existe un pool separado en la API para cada rol de PostgreSQL:
  `biblioteca_lector`, `biblioteca_bibliotecario`,
  `biblioteca_administrador`, `biblioteca_auditor` y
  `biblioteca_api_login`.
- Los roles de aplicación no son superusuarios, no pueden crear bases ni roles
  y no tienen herencia.
- El rol `biblioteca_api_login` solo puede ejecutar `auth_info(text)`.
- El bibliotecario no puede consultar ni modificar cuentas ni reportes.
- El administrador no puede consultar reportes ni hashes directamente.
- El auditor solo puede consultar las cuatro vistas de reportes.
- Las contraseñas de las cuentas existentes están almacenadas con hashes
  bcrypt válidos.
- `POST /login` valida usuario y contraseña y devuelve una sesión con token
  Bearer.
- La API usa consultas parametrizadas y traduce errores de PostgreSQL a
  respuestas HTTP.
- `/docs` y `/openapi.json` responden correctamente.
- Las rutas actuales protegen operaciones por perfil tanto en Express como en
  PostgreSQL.
- Se cuenta con pruebas ejecutables de privilegios en
  [`pruebas-permisos.sql`](../postgres/scripts/pruebas-permisos.sql).

### Pendientes

- Completar el CRUD y las operaciones de baja lógica requeridas por la
  definición.
- Corregir los scripts de carga para que nunca vuelvan a insertar contraseñas
  en texto plano.
- Definir si la carga masiva se expone por HTTP o se mantiene como proceso SQL
  documentado.
- Completar las modificaciones de cuentas y baja lógica antes de marcar el
  CRUD como cerrado.
- Corregir una discrepancia documentada en el Hito 5: el documento de auditoría
  todavía contiene afirmaciones históricas o limitaciones que ya no representan
  el estado actual.

## 3. Seguridad y contraseñas

### 3.1 Riesgo de recarga limpia

Los scripts de carga semilla contienen contraseñas SQL en texto plano:

- [`S14-carga-lectores.sql`](../postgres/scripts/S14-carga-lectores.sql)
  inserta `123456`.
- [`S14-carga-bibliotecarios.sql`](../postgres/scripts/S14-carga-bibliotecarios.sql)
  inserta `123456`.

Estos scripts hacen que una recarga vuelva a introducir valores no válidos para
`bcrypt.compare`, aunque la base actual haya sido migrada posteriormente.

### Acción requerida

Modificar los scripts de carga para que:

- Todas las cuentas semilla se crean con una contraseña bcrypt válida.
- Cada login de prueba tenga una contraseña conocida documentada.
- No quede ninguna asignación directa de texto plano en
  `cuenta_usuario.login_contrasena`.
- La carga sea repetible con `reiniciar=1`.
- La migración o generación de hashes se ejecute después de cargar lectores y
  bibliotecarios.

Ejemplo conceptual de generación fuera de PostgreSQL:

```javascript
import bcrypt from 'bcryptjs';

const hash = await bcrypt.hash('biblioteca2026', 10);
```

El hash puede transferirse a PostgreSQL como parámetro. PostgreSQL debe seguir
validando que el valor recibido tenga formato bcrypt.

### Criterio de cierre

Cumplido cuando:

1. Una recarga limpia produce 27 o más cuentas con hashes `$2`.
2. Los usuarios documentados pueden iniciar sesión.
3. Ningún valor de `login_contrasena` coincide con una contraseña conocida en
   texto plano.
4. No existe un `INSERT` o `UPDATE` que escriba literalmente `123456`,
   `biblioteca2026` u otra contraseña sin procesar en la tabla de cuentas.

## 4. Baja lógica y administración

La definición exige baja o inactivación de libros, lectores y cuentas de
bibliotecario. El esquema actual no tiene columnas `activo` o `activa`.

### Cambios mínimos requeridos

Agregar una columna booleana a las entidades que deben desactivarse:

```sql
ALTER TABLE biblioteca.libro
  ADD COLUMN activo boolean NOT NULL DEFAULT true;

ALTER TABLE biblioteca.lector
  ADD COLUMN activo boolean NOT NULL DEFAULT true;

ALTER TABLE biblioteca.bibliotecario
  ADD COLUMN activo boolean NOT NULL DEFAULT true;
```

No es obligatorio usar exactamente esos nombres si el esquema conserva el
nombre y se documenta claramente. Sí es obligatorio que:

- Las bajas sean lógicas, no borrado físico.
- El historial de préstamos permanezca disponible.
- Una entidad desactivada no pueda iniciar sesión ni usar préstamos.
- La baja sea visible desde API y PostgreSQL.

### Préstamos con usuarios desactivados

El procedimiento `registrar_prestamo` debe rechazar lectores inactivos.

Ejemplo conceptual de regla:

```sql
IF NOT EXISTS (
  SELECT 1
  FROM biblioteca.lector
  WHERE documento = p_documento
    AND activo
) THEN
  RAISE EXCEPTION 'El lector % está inactivo', p_documento;
END IF;
```

Si bibliotecario y lector comparten la tabla `cuenta_usuario`, también debe
validarse `cuenta_usuario.activa` o el campo equivalente.

## 5. Endpoints pendientes del Hito 5

### Libros

Agregar a la ruta de libros una operación de desactivación autorizada
exclusivamente para bibliotecario.

Ejemplo REST:

```text
PATCH /libros/{codigo}
Authorization: Bearer <token_bibliotecario>
{"activo": false}
```

La operación debe:

- Devolver `404` si el libro no existe.
- Devolver `200` con el estado actualizado.
- No borrar unidades ni historial.
- Ser denegada a lector, administrador y auditor.

### Lectores

Agregar desactivación autorizada para bibliotecario.

Ejemplo REST:

```text
PATCH /lectores/{documento}
Authorization: Bearer <token_bibliotecario>
{"activo": false}
```

Debe impedirse el login y nuevos préstamos del lector desactivado.

### Administrador

Completar la gestión de cuentas de bibliotecario:

- `PATCH /cuentas/{id_cuenta}` para modificar usuario o nombre.
- `PATCH /cuentas/{id_cuenta}` con `{"activa": false}` para desactivar.
- Mantener fuera de alcance las operaciones sobre cuentas lectoras.
- Mantener prohibido el acceso a libros, préstamos y reportes.

Todas las modificaciones deben ocurrir mediante funciones controladas o permisos
por columna. No se debe conceder al administrador un privilegio amplio sobre
todo el esquema.

## 6. Privilegios por perfil

Antes del cierre deben verificarse explícitamente:

- Lector:
  - Puede consultar catálogo.
  - Puede consultar solo su historial.
  - No puede registrar préstamos.
  - No puede consultar tablas o reportes ajenos.
- Bibliotecario:
  - Puede gestionar libros, lectores y préstamos.
  - Puede crear lectores mediante la función autorizada.
  - No puede administrar cuentas de bibliotecario.
  - No puede consultar reportes agregados.
- Administrador:
  - Puede consultar y crear cuentas de bibliotecario.
  - Puede desactivar o editar cuentas de bibliotecario mediante operación
    controlada.
  - No puede modificar libros o préstamos.
  - No puede consultar reportes.
- Auditor:
  - Puede leer únicamente las cuatro vistas de reportes.
  - No puede modificar cualquier dato operativo.
- API login:
  - Puede ejecutar únicamente `auth_info(text)`.
  - No puede leer `cuenta_usuario` directamente.

La comprobación debe seguir ejecutándose desde
[`pruebas-permisos.sql`](../postgres/scripts/pruebas-permisos.sql).

## 7. Login y sesiones

La implementación actual usa un `Map` en memoria. Es aceptable para el alcance
del curso, pero debe cumplirse lo siguiente:

- El token debe producirse solo después de verificar correctamente bcrypt.
- `usuario` inexistente y contraseña incorrecta deben responder igual o evitar
  revelar cuál dato falló.
- La cuenta desactivada no debe iniciar sesión.
- Un cambio de perfil o desactivación no debe permitir reutilizar una sesión
  anterior.
- Las rutas deben seguir recibiendo `req.sesion.lector_documento`,
  `req.sesion.id_empleado` o `req.sesion.id_cuenta` desde la sesión; no deben
  aceptar el documento o empleado de manera libre por el cuerpo o URL.

## 8. Documentación OpenAPI

OpenAPI debe documentar todos los endpoints expuestos, incluidos:

- Códigos de éxito y error reales.
- Perfiles autorizados.
- Esquemas de entrada y salida.
- Endpoint de login.
- Operaciones sobre libros y lectores.
- Operaciones sobre cuentas.
- Operaciones sobre préstamos y devoluciones.
- Los cuatro reportes.

Debe verificarse específicamente que no aparezcan endpoints documentados que
todavía no existan. Las rutas implementadas deben coincidir con
[`openapi.js`](../node/proyecto/src/openapi.js) y con los routers de
[`src/rutas`](../node/proyecto/src/rutas).

La documentación debe seguir accesible en `/docs` y como JSON en
`/openapi.json`.

## 9. Pruebas requeridas

Agregar una colección de pruebas HTTP reproducible para los perfiles. Puede
ser `.http`, Postman, Thunder Client o `curl`.

**Estado actual:** se agregó la colección
[`pruebas.http`](../node/proyecto/pruebas.http) con 15 casos principales.
Los casos deben verificarse sobre el entorno levantado y pueden requerir
ajustar datos cuando una prueba anterior haya modificado préstamos o cuentas.

Debe incluir al menos:

| Caso | Resultado esperado |
|---|---|
| Login correcto para cuatro perfiles | `200` |
| Login con contraseña incorrecta | `401` |
| Login sin credenciales | `400` |
| Lector accede a su historial | `200` |
| Lector consulta reporte agregado | `403` |
| Bibliotecario crea o modifica un libro | `201` / `200` |
| Bibliotecario intenta leer reportes | `403` |
| Auditor consulta los cuatro reportes | `200` |
| Auditor modifica un libro | `403` |
| Administrador crea bibliotecario | `201` |
| Administrador intenta consultar reportes | `403` |
| Contraseña menor de ocho caracteres | `400` |
| Documento o usuario duplicado | `409` |
| Unidad ocupada usada en préstamo | `422` |
| Lector con mora intenta prestar | `422` |
| Lector con tres préstamos activos intenta prestar | `422` |
| Préstamo inexistente intenta devolución | `422` |

Los casos denegados deben probar tanto el middleware Express como los permisos
reales de PostgreSQL.

## 10. Evidencia de cierre

Guardar o registrar en el repositorio:

- Resultado final de `pruebas-permisos.sql`.
- Captura o salida del login de los cuatro perfiles.
- Captura o salida de al menos un `403` por perfil fuera de privilegio.
- Resultados de las rutas de libros, lectores, préstamos, cuentas y reportes.
- Evidencia de `/docs` y `/openapi.json`.
- Captura o salida de una recarga limpia sin contraseñas en texto plano.

## 11. Lista final de aceptación del Hito 5

- [ ] Cuatro roles de perfil respaldados por roles reales de PostgreSQL.
- [ ] Rol adicional de login limitado a `auth_info`.
- [ ] Ningún rol de aplicación conectado como superusuario.
- [ ] Todas las cuentas aplicativas almacenan hashes bcrypt válidos.
- [ ] Un inicio limpio mantiene funcionando el login.
- [ ] API separada por pools de conexión según perfil.
- [ ] Login distingue perfil y devuelve token.
- [ ] Bibliotecario puede operar los recursos permitidos.
- [ ] Administrador puede crear y administrar cuentas de bibliotecario.
- [ ] Auditor puede consultar solo los cuatro reportes.
- [ ] Lector puede consultar solo su propio historial.
- [ ] CRUD necesario implementado o explícitamente completado con baja lógica.
- [ ] Toda comunicación a PostgreSQL pasa por la API.
- [ ] OpenAPI coincide con las rutas implementadas.
- [x] Colección de pruebas incluida y ejecutable.
- [ ] Evidencias finales registradas en el repositorio.

## 12. Orden recomendado de cierre

1. Agregar baja lógica al esquema.
2. Crear funciones encapsuladas para desactivar y editar entidades.
3. Otorgar los privilegios mínimos correspondientes.
4. Corregir los scripts de carga de contraseñas.
5. Actualizar o agregar los endpoints REST mínimos.
6. Actualizar OpenAPI.
7. Ejecutar nuevamente la batería de permisos.
8. Ejecutar la colección HTTP completa.
9. Actualizar la documentación técnica general sin mezclar pendientes del Hito 6.
