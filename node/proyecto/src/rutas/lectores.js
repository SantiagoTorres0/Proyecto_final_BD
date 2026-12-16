import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { requiere, purgarSesionesDe } from '../auth.js';

export const rutasLectores = Router();

const texto = (v) => typeof v === 'string' && v.trim() !== '';
const soloDigitos = (v, min, max) => new RegExp(`^\\d{${min},${max}}$`).test(String(v ?? ''));

/**
 * @openapi
 * /lectores:
 *   get:
 *     tags: [Lectores]
 *     summary: Listar lectores registrados (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: "Lista de lectores con indicador de mora" }
 */
rutasLectores.get('/lectores', requiere('bibliotecario'), async (req, res) => {
  const { rows } = await req.db.query(
    `SELECT l.documento, l.nombre, l.correo, l.telefono, l.activo,
            EXISTS (SELECT 1 FROM biblioteca.v_prestamo_en_mora m
                     WHERE m.id_lector = l.documento) AS en_mora
       FROM biblioteca.lector l
      ORDER BY l.nombre`
  );
  res.json(rows);
});

/**
 * @openapi
 * /lectores:
 *   post:
 *     tags: [Lectores]
 *     summary: Crear cuenta y perfil de lector (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [documento, usuario, contrasena, nombre, correo, telefono]
 *             properties:
 *               documento: { type: integer, example: 1094900111 }
 *               usuario: { type: string, example: "laura.rios" }
 *               contrasena: { type: string, example: "claveSegura123" }
 *               nombre: { type: string, example: "Laura Ríos" }
 *               correo: { type: string, example: "laura@ejemplo.edu.co" }
 *               telefono: { type: string, example: "3001234567" }
 *     responses:
 *       201: { description: "Lector y cuenta creados" }
 *       400: { description: "Datos inválidos o contraseña menor a 8 caracteres" }
 *       409: { description: "Documento, usuario o correo duplicado" }
 */
rutasLectores.post('/lectores', requiere('bibliotecario'), async (req, res) => {
  const { documento, usuario, contrasena, nombre, correo, telefono } = req.body ?? {};

  if (!soloDigitos(documento, 6, 15)) {
    return res.status(400).json({ error: 'El documento debe tener entre 6 y 15 dígitos' });
  }
  if (!texto(usuario) || !texto(nombre) || !texto(correo)) {
    return res.status(400).json({ error: 'Se requieren usuario, nombre y correo' });
  }
  if (!soloDigitos(telefono, 7, 15)) {
    return res.status(400).json({ error: 'El teléfono debe tener entre 7 y 15 dígitos' });
  }
  if (typeof contrasena !== 'string' || contrasena.length < 8) {
    return res.status(400).json({ error: 'La contraseña debe tener al menos 8 caracteres' });
  }

  const hash = await bcrypt.hash(contrasena, 10);
  const { rows } = await req.db.query(
    'SELECT biblioteca.crear_cuenta_lector(NULL, $1, $2, $3, $4, $5, $6, $7) AS id_cuenta',
    [documento, usuario, hash, nombre, correo, telefono, req.sesion.id_cuenta]
  );

  res.status(201).json({
    id_cuenta: rows[0].id_cuenta,
    documento,
    usuario,
    nombre,
    correo,
    telefono,
  });
});

/**
 * @openapi
 * /lectores/{documento}:
 *   patch:
 *     tags: [Lectores]
 *     summary: Actualizar datos de contacto o dar de baja a un lector (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: documento
 *         required: true
 *         schema: { type: integer }
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             properties:
 *               nombre: { type: string }
 *               correo: { type: string }
 *               telefono: { type: string }
 *               activo: { type: boolean, description: "true reactiva; false inactiva" }
 *     responses:
 *       200: { description: "Lector actualizado" }
 *       400: { description: "Datos no válidos o reactivación no soportada" }
 *       404: { description: "Lector no encontrado" }
 *       409: { description: "Correo duplicado" }
 */
rutasLectores.patch('/lectores/:documento', requiere('bibliotecario'), async (req, res) => {
  const documento = req.params.documento;
  const { nombre, correo, telefono, activo } = req.body ?? {};

  if (!soloDigitos(documento, 6, 15)) {
    return res.status(400).json({ error: 'El documento debe tener entre 6 y 15 dígitos' });
  }
  if (nombre === undefined && correo === undefined && telefono === undefined && activo === undefined) {
    return res.status(400).json({ error: 'Indique nombre, correo, telefono o activo' });
  }
  if ((nombre !== undefined && !texto(nombre)) || (correo !== undefined && !texto(correo))) {
    return res.status(400).json({ error: 'nombre y correo no pueden estar vacíos' });
  }
  if (telefono !== undefined && !soloDigitos(telefono, 7, 15)) {
    return res.status(400).json({ error: 'El teléfono debe tener entre 7 y 15 dígitos' });
  }
  if (activo !== undefined && typeof activo !== 'boolean') {
    return res.status(400).json({ error: 'activo debe ser true o false' });
  }

  if (nombre !== undefined || correo !== undefined || telefono !== undefined) {
    // COALESCE conserva el valor actual de los campos que no llegan en la petición.
    const { rows } = await req.db.query(
      `UPDATE biblioteca.lector
          SET nombre   = COALESCE($2, nombre),
              correo   = COALESCE($3, correo),
              telefono = COALESCE($4, telefono)
        WHERE documento = $1
        RETURNING documento`,
      [documento, nombre ?? null, correo ?? null, telefono ?? null]
    );
    if (rows.length === 0) {
      return res.status(404).json({ error: 'Lector no encontrado' });
    }
  }

  if (activo !== undefined) {
    const { rows } = await req.db.query(
      'SELECT id_cuenta FROM biblioteca.lector WHERE documento = $1',
      [documento]
    );
    if (rows.length === 0) {
      return res.status(404).json({ error: 'Lector no encontrado' });
    }
    if (activo) {
      await req.db.query('SELECT biblioteca.reactivar_lector($1)', [documento]);
    } else {
      await req.db.query('SELECT biblioteca.desactivar_lector($1)', [documento]);
      // Las sesiones abiertas de ese lector dejan de valer de inmediato.
      purgarSesionesDe(rows[0].id_cuenta);
    }
  }

  const { rows } = await req.db.query(
    'SELECT documento, nombre, correo, telefono, activo FROM biblioteca.lector WHERE documento = $1',
    [documento]
  );
  if (rows.length === 0) {
    return res.status(404).json({ error: 'Lector no encontrado' });
  }
  res.json(rows[0]);
});