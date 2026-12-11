import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { requiere } from '../auth.js';

export const rutasCuentas = Router();

/**
 * @openapi
 * /cuentas:
 *   get:
 *     tags: [Cuentas]
 *     summary: Listar cuentas de bibliotecario sin exponer hashes (solo administrador)
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: Lista de cuentas de bibliotecario }
 */
rutasCuentas.get('/cuentas', requiere('administrador'), async (req, res) => {
  // La función expuesta oculta contraseñas y datos ajenos al administrador.
  const { rows } = await req.db.query('SELECT * FROM biblioteca.cuentas_bibliotecario()');
  res.json(rows);
});

/**
 * @openapi
 * /cuentas:
 *   post:
 *     tags: [Cuentas]
 *     summary: Crear una nueva cuenta de bibliotecario (solo administrador)
 *     security: [{ bearerAuth: [] }]
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [usuario, contrasena, nombre]
 *             properties:
 *               usuario: { type: string, example: "pedro.gomez" }
 *               contrasena: { type: string, example: "claveAdmin123" }
 *               nombre: { type: string, example: "Pedro Gómez" }
 *     responses:
 *       201: { description: Cuenta de bibliotecario creada }
 *       400: { description: Contraseña menor a 8 caracteres }
 *       409: { description: Nombre de usuario duplicado }
 */
rutasCuentas.post('/cuentas', requiere('administrador'), async (req, res) => {
  const { usuario, contrasena, nombre } = req.body ?? {};
  // Valida todos los campos antes de generar el hash bcrypt.
  if (!usuario || !nombre || !contrasena || String(contrasena).length < 8) {
    return res.status(400).json({ error: 'Se requiere usuario, nombre y contraseña de al menos 8 caracteres' });
  }

  const hash = await bcrypt.hash(String(contrasena), 10);
  // Los parámetros evitan concatenar datos del usuario dentro del SQL.
  const { rows } = await req.db.query(
    'SELECT biblioteca.crear_cuenta_bibliotecario(NULL, NULL, $1, $2, $3, $4) AS id_cuenta',
    [usuario, hash, nombre, req.sesion.id_cuenta]
  );

  res.status(201).json({
    id_cuenta: rows[0].id_cuenta,
    usuario,
    nombre,
    perfil: 'bibliotecario',
  });
});
