import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasPrestamos = Router();

const texto = (v) => typeof v === 'string' && v.trim() !== '';

/**
 * @openapi
 * /prestamo-opciones:
 *   get:
 *     tags: [Préstamos]
 *     summary: Consultar opciones elegibles para el mostrador (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: "Lectores elegibles, ejemplares disponibles y préstamos abiertos" }
 */
rutasPrestamos.get('/prestamo-opciones', requiere('bibliotecario'), async (req, res) => {
  const [lectores, ejemplares, prestamosAbiertos] = await Promise.all([
    req.db.query(
      `SELECT l.documento, l.nombre
         FROM biblioteca.lector l
        WHERE l.activo
          AND NOT EXISTS (
            SELECT 1 FROM biblioteca.v_prestamo_en_mora m WHERE m.id_lector = l.documento
          )
          AND (
            SELECT count(*) FROM biblioteca.prestamo p
             WHERE p.id_lector = l.documento AND p.fecha_devolucion IS NULL
          ) < 3
        ORDER BY l.nombre`
    ),
    req.db.query(
      `SELECT u.codigo_unit, l.titulo
         FROM biblioteca.v_unidad vu
         JOIN biblioteca.unidad u ON u.codigo_unit = vu.codigo_unit
         JOIN biblioteca.libro l ON l.codigo = u.codigo_libro
        WHERE vu.disponibilidad AND l.activo
        ORDER BY l.titulo, u.codigo_unit`
    ),
    req.db.query(
      `SELECT p.id_prestamo, p.id_lector, l.nombre AS nombre_lector, p.codigo, b.titulo
         FROM biblioteca.prestamo p
         JOIN biblioteca.lector l ON l.documento = p.id_lector
         JOIN biblioteca.unidad u ON u.codigo_unit = p.codigo
         JOIN biblioteca.libro b ON b.codigo = u.codigo_libro
        WHERE p.fecha_devolucion IS NULL
        ORDER BY p.id_prestamo`
    ),
  ]);
  res.json({
    lectores: lectores.rows,
    ejemplares: ejemplares.rows,
    prestamos_abiertos: prestamosAbiertos.rows,
  });
});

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
 *         description: Si es true, solo préstamos sin devolución
 *     responses:
 *       200: { description: "Lista de préstamos" }
 */
rutasPrestamos.get('/prestamos', requiere('bibliotecario'), async (req, res) => {
  // Solo el valor literal true activa el filtro de préstamos sin devolución.
  const sql = req.query.abiertos === 'true'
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
 *       201: { description: "Préstamo registrado" }
 *       400: { description: "Datos no válidos" }
 *       404: { description: "Lector o unidad no existe" }
 *       422: { description: "Regla de negocio violada: mora, límite de préstamos o unidad ocupada" }
 */
rutasPrestamos.post('/prestamos', requiere('bibliotecario'), async (req, res) => {
  const { documento, codigo_unit } = req.body ?? {};
  if (!Number.isInteger(documento) || !texto(codigo_unit)) {
    return res.status(400).json({ error: 'Se requiere documento (entero) y codigo_unit' });
  }

  // id_empleado sale de la sesión: si el cuerpo trae otro valor, se ignora.
  // Las reglas de mora, cupo y unidad disponible las aplica la base.
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.registrar_prestamo($1, $2, $3)',
    [documento, codigo_unit, req.sesion.id_empleado]
  );
  res.status(201).json(rows[0]);
});

/**
 * @openapi
 * /devoluciones:
 *   post:
 *     tags: [Devoluciones]
 *     summary: Registrar la devolución de un préstamo (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [id_prestamo]
 *             properties:
 *               id_prestamo: { type: integer, example: 42 }
 *     responses:
 *       200: { description: "Devolución registrada" }
 *       400: { description: "id_prestamo no válido" }
 *       422: { description: "El préstamo no existe o ya fue devuelto" }
 */
rutasPrestamos.post('/devoluciones', requiere('bibliotecario'), async (req, res) => {
  const { id_prestamo } = req.body ?? {};
  if (!Number.isInteger(id_prestamo)) {
    return res.status(400).json({ error: 'id_prestamo debe ser entero' });
  }

  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.registrar_devolucion($1)',
    [id_prestamo]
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
 *       200: { description: "Préstamos del lector de la sesión actual" }
 */
rutasPrestamos.get('/mis-prestamos', requiere('lector'), async (req, res) => {
  // El documento sale del token. Un parámetro documento en la URL se ignora.
  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.historial_lector($1)',
    [req.sesion.lector_documento]
  );
  res.json(rows);
});
