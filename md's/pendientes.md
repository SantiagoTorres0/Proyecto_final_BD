# Pendientes del Hito 5

Estado documentado al 14 de diciembre de 2026.

## Bloqueantes

- [x] Levantar la API Node; el proceso caía al resolver `dotenv` en
  `node/proyecto/src/server.js`.
- [x] Confirmar la instalación del módulo `dotenv` dentro del contenedor Node
  sin depender de un estado de caché o `node_modules` anterior.
- [x] Ejecutar nuevamente `roles.sql` sobre una base reconstruida o restaurada.
- [x] Confirmar que están desplegadas las funciones:
  - `desactivar_lector(bigint)`;
  - `editar_cuenta_bibliotecario(integer, text, text)`;
  - `desactivar_cuenta_bibliotecario(integer)`.
- [x] Ejecutar `pruebas-permisos.sql` hasta que termine sin errores.
- [x] Ejecutar la colección `node/proyecto/pruebas.http` completa.

## API y documentación

- [x] Verificar `GET /openapi.json` con respuesta `200`.
- [x] Verificar `/docs` con respuesta `200`.
- [x] Verificar login del lector con `mariana.gomez@correo-ejemplo.edu.co`.
- [x] Verificar login del bibliotecario con `bib001`.
- [x] Verificar login del administrador con `admin`.
- [x] Verificar login del auditor con `auditor`.
- [x] Verificar al menos un `403` para bibliotecario, lector, administrador y auditor.
- [x] Verificar préstamos, unidad ocupada, mora y límite de tres préstamos activos.
- [x] Verificar edición y baja lógica de libros.
- [x] Verificar edición y baja lógica de lectores.
- [x] Verificar edición y baja lógica de cuentas de bibliotecario.
- [x] Confirmar que OpenAPI coincide con `PATCH /libros/{codigo}`,
  `PATCH /lectores/{documento}`, `POST /devoluciones` y `PATCH /cuentas/{id}`.

## Contraseñas y carga limpia

- [ ] Confirmar que una recarga limpia crea al menos 27 cuentas con hashes `$2`.
- [ ] Confirmar que ningún script inserta o actualiza una contraseña conocida
  directamente en `cuenta_usuario.login_contrasena`.
- [ ] Mantener una contraseña de demostración conocida en la documentación.
- [ ] Verificar login de todas las cuentas semilla después de reconstruir la base.
- [ ] Definir si la carga masiva queda como proceso SQL documentado o endpoint HTTP.

## Privilegios

- [ ] Confirmar que el lector solo consulta catálogo e historial propio.
- [ ] Confirmar que el bibliotecario gestiona libros, lectores y préstamos.
- [ ] Confirmar que el bibliotecario no lee cuentas ni reportes.
- [ ] Confirmar que el administrador solo administra cuentas de bibliotecario.
- [ ] Confirmar que el administrador no modifica libros, préstamos ni reportes.
- [ ] Confirmar que el auditor solo lee las cuatro vistas de reportes.
- [ ] Confirmar que `biblioteca_api_login` solo ejecuta `auth_info(text)`.

## Evidencias de cierre

- [ ] Guardar salida final de `pruebas-permisos.sql`.
- [ ] Guardar salida de login de los cuatro perfiles.
- [ ] Guardar al menos un `403` por perfil fuera de privilegio.
- [ ] Guardar pruebas HTTP de libros, lectores, préstamos, cuentas y reportes.
- [ ] Guardar evidencia de `/docs` y `/openapi.json`.
- [ ] Guardar evidencia de una recarga limpia sin contraseñas en texto plano.

## Estado actual ya implementado

- [x] Esquema normalizado PostgreSQL 16.
- [x] Cinco roles aplicativos no superusuario.
- [x] Pool separado por perfil en Node.
- [x] Login bcrypt con sesiones en memoria.
- [x] Rutas REST principales implementadas.
- [x] Cuatro reportes implementados.
- [x] OpenAPI y Scalar configurados.
- [x] 27 cuentas con prefijo bcrypt verificadas.
- [x] Colección HTTP `pruebas.http` incluida.
