import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasPrestamos = Router();

/**
 * @openapi
 * /prestamos:
 *   get:
 *     tags: [Préstamos]
 *     summary: Listar préstamos (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: query
 *         name: abiertos
 *         schema: { type: boolean }
 *     responses:
 *       200: { description: Lista de préstamos }
 */
rutasPrestamos.get('/prestamos', requiere('bibliotecario'), async (req, res) => {
  const soloAbiertos = req.query.abiertos === 'true';
  // Solo el valor literal true activa el filtro de préstamos sin devolución.
  const sql = soloAbiertos
    ? 'SELECT * FROM biblioteca.prestamo WHERE fecha_devolucion IS NULL ORDER BY fecha_prestamo DESC'
    : 'SELECT * FROM biblioteca.prestamo ORDER BY fecha_prestamo DESC';
  const { rows } = await req.db.query(sql);
  res.json(rows);
});

/**
 * @openapi
 * /prestamos:
 *   post:
 *     tags: [Préstamos]
 *     summary: Registrar un nuevo préstamo (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [documento, codigo_unit]
 *             properties:
 *               documento: { type: integer, example: 1000000001 }
 *               codigo_unit: { type: string, example: "U-001-1" }
 *     responses:
 *       201: { description: Préstamo registrado }
 *       422: { description: Regla de negocio violada (mora, límite de 3, unidad ocupada) }
 */
rutasPrestamos.post('/prestamos', requiere('bibliotecario'), async (req, res) => {
  const { documento, codigo_unit } = req.body ?? {};
  // La función SQL aplica las reglas de mora, cupo y unidad disponible.
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.registrar_prestamo($1, $2, $3)',
    [documento, codigo_unit, req.sesion.id_empleado]
  );
  res.status(201).json(rows[0]);
});

/**
 * @openapi
 * /prestamos/{id}/devolucion:
 *   post:
 *     tags: [Préstamos]
 *     summary: Registrar la devolución de un préstamo (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema: { type: integer }
 *     responses:
 *       200: { description: Devolución registrada }
 *       422: { description: El préstamo no existe o ya fue devuelto }
 */
rutasPrestamos.post('/prestamos/:id/devolucion', requiere('bibliotecario'), async (req, res) => {
  // La función registra la devolución y devuelve la fecha actual del servidor.
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.registrar_devolucion($1)',
    [req.params.id]
  );
  res.json(rows[0]);
});

/**
 * @openapi
 * /mis-prestamos:
 *   get:
 *     tags: [Préstamos]
 *     summary: Consultar historial de préstamos del lector autenticado
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: Préstamos del lector de la sesión actual }
 */
rutasPrestamos.get('/mis-prestamos', requiere('lector'), async (req, res) => {
  // Usa el documento asociado al token, no un documento enviado por el cliente.
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.historial_lector($1)',
    [req.sesion.lector_documento]
  );
  res.json(rows);
});
