import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasLectores = Router();

/**
 * @openapi
 * /lectores:
 *   get:
 *     tags: [Lectores]
 *     summary: Listar lectores registrados (solo bibliotecario)
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: Lista de lectores }
 */
rutasLectores.get('/lectores', requiere('bibliotecario'), async (req, res) => {
  const { rows } = await req.db.query(
    // Incluye mora calculada sin cambiar tablas ni exponer credenciales.
    `SELECT l.documento, l.nombre, l.correo, l.telefono,
            EXISTS (SELECT 1 FROM biblioteca.v_prestamo_en_mora m WHERE m.id_lector = l.documento) AS en_mora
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
 *       201: { description: Lector y cuenta creados }
 *       400: { description: Contraseña débil o datos inválidos }
 *       409: { description: Documento, usuario o correo duplicado }
 */
rutasLectores.post('/lectores', requiere('bibliotecario'), async (req, res) => {
  const { documento, usuario, contrasena, nombre, correo, telefono } = req.body ?? {};
  // La API rechaza contraseñas cortas antes de generar el hash.
  if (!contrasena || String(contrasena).length < 8) {
    return res.status(400).json({ error: 'La contraseña debe tener al menos 8 caracteres' });
  }

  const hash = await bcrypt.hash(String(contrasena), 10);
  // Pasa el hash y el bibliotecario creador a una rutina con SQL seguro.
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
 *   put:
 *     tags: [Lectores]
 *     summary: Actualizar datos de contacto de un lector (solo bibliotecario)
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
 *             required: [nombre, correo, telefono]
 *             properties:
 *               nombre: { type: string }
 *               correo: { type: string }
 *               telefono: { type: string }
 *     responses:
 *       200: { description: Lector actualizado }
 *       404: { description: Lector no encontrado }
 */
rutasLectores.put('/lectores/:documento', requiere('bibliotecario'), async (req, res) => {
  const { nombre, correo, telefono } = req.body ?? {};
  // RETURNING permite confirmar qué fila fue modificada y responderla al cliente.
  const { rows } = await req.db.query(
    `UPDATE biblioteca.lector
     SET nombre = $2, correo = $3, telefono = $4
     WHERE documento = $1
     RETURNING documento, nombre, correo, telefono`,
    [req.params.documento, nombre, correo, telefono]
  );
  if (rows.length === 0) return res.status(404).json({ error: 'Lector no encontrado' });
  res.json(rows[0]);
});
