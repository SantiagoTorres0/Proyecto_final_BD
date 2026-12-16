import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { requiere, purgarSesionesDe } from '../auth.js';

export const rutasCuentas = Router();

const MIN_CONTRASENA = 8;
const texto = (v) => typeof v === 'string' && v.trim() !== '';

/**
 * @openapi
 * /cuentas:
 *   get:
 *     tags: [Cuentas]
 *     summary: Listar cuentas de bibliotecario sin exponer hashes (solo administrador)
 *     security: [{ bearerAuth: [] }]
 *     responses:
 *       200: { description: "Lista de cuentas de bibliotecario" }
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
 *       201: { description: "Cuenta de bibliotecario creada" }
 *       400: { description: "Datos incompletos o contraseña menor a 8 caracteres" }
 *       409: { description: "Nombre de usuario duplicado" }
 */
rutasCuentas.post('/cuentas', requiere('administrador'), async (req, res) => {
  const { usuario, contrasena, nombre } = req.body ?? {};
  if (!texto(usuario) || !texto(nombre) || typeof contrasena !== 'string' || contrasena.length < MIN_CONTRASENA) {
    return res.status(400).json({
      error: `Se requiere usuario, nombre y contraseña de al menos ${MIN_CONTRASENA} caracteres`,
    });
  }

  // La contraseña nunca se guarda: solo viaja el hash bcrypt a la función SQL.
  const hash = await bcrypt.hash(contrasena, 10);
  const { rows } = await req.db.query(
    'SELECT biblioteca.crear_cuenta_bibliotecario(NULL, NULL, $1, $2, $3, $4) AS id_cuenta',
    [usuario, hash, nombre, req.sesion.id_cuenta]
  );

  res.status(201).json({ id_cuenta: rows[0].id_cuenta, usuario, nombre, perfil: 'bibliotecario' });
});

/**
 * @openapi
 * /cuentas/{id}:
 *   patch:
 *     tags: [Cuentas]
 *     summary: Editar o desactivar una cuenta de bibliotecario (solo administrador)
 *     security: [{ bearerAuth: [] }]
 *     parameters:
 *       - in: path
 *         name: id
 *         required: true
 *         schema: { type: integer }
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             properties:
 *               usuario: { type: string }
 *               nombre: { type: string }
 *               activa: { type: boolean, description: "true reactiva; false inactiva" }
 *     responses:
 *       200: { description: "Cuenta actualizada" }
 *       400: { description: "Datos no válidos" }
 *       404: { description: "Cuenta de bibliotecario no encontrada" }
 *       409: { description: "Nombre de usuario duplicado" }
 */
rutasCuentas.patch('/cuentas/:id', requiere('administrador'), async (req, res) => {
  const id = Number(req.params.id);
  const { usuario, nombre, activa } = req.body ?? {};

  if (!Number.isInteger(id)) {
    return res.status(400).json({ error: 'El id de la cuenta debe ser entero' });
  }
  if (usuario === undefined && nombre === undefined && activa === undefined) {
    return res.status(400).json({ error: 'Indique usuario, nombre o activa' });
  }
  if ((usuario !== undefined && !texto(usuario)) || (nombre !== undefined && !texto(nombre))) {
    return res.status(400).json({ error: 'usuario y nombre no pueden estar vacíos' });
  }
  if (activa !== undefined && typeof activa !== 'boolean') {
    return res.status(400).json({ error: 'activa debe ser true o false' });
  }

  if (usuario !== undefined || nombre !== undefined) {
    await req.db.query(
      'SELECT biblioteca.editar_cuenta_bibliotecario($1, $2, $3)',
      [id, usuario ?? null, nombre ?? null]
    );
  }
  if (activa !== undefined) {
    if (activa) {
      await req.db.query('SELECT biblioteca.reactivar_cuenta_bibliotecario($1)', [id]);
    } else {
      await req.db.query('SELECT biblioteca.desactivar_cuenta_bibliotecario($1)', [id]);
      // Las sesiones abiertas de esa cuenta dejan de valer de inmediato.
      purgarSesionesDe(id);
    }
  }

  const { rows } = await req.db.query(
    'SELECT * FROM biblioteca.cuentas_bibliotecario() WHERE id_cuenta = $1',
    [id]
  );
  if (rows.length === 0) {
    return res.status(404).json({ error: 'Cuenta de bibliotecario no encontrada' });
  }
  res.json(rows[0]);
});