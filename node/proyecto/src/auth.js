import crypto from 'node:crypto';
import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { pools } from './db.js';

// Sesiones en memoria: token -> datos de la cuenta. Se pierden al reiniciar la API.
const sesiones = new Map();

// Si el usuario no existe se compara contra este hash, para que la respuesta
// tarde lo mismo que con un usuario real y no revele si la cuenta existe.
const HASH_REFERENCIA = bcrypt.hashSync('referencia-sin-uso', 10);

export const rutasAuth = Router();

/**
 * @openapi
 * /login:
 *   post:
 *     tags: [Autenticación]
 *     summary: Iniciar sesión y obtener token Bearer
 *     security: []
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [usuario, contrasena]
 *             properties:
 *               usuario: { type: string, example: "bib001" }
 *               contrasena: { type: string, example: "biblioteca2026" }
 *     responses:
 *       200: { description: "Token de sesión y datos del perfil" }
 *       400: { description: "Faltan credenciales" }
 *       401: { description: "Usuario o contraseña incorrectos" }
 */
rutasAuth.post('/login', async (req, res) => {
  const { usuario, contrasena } = req.body ?? {};
  if (typeof usuario !== 'string' || typeof contrasena !== 'string' || !usuario || !contrasena) {
    return res.status(400).json({ error: 'Debe enviar usuario y contrasena' });
  }

  // auth_info solo devuelve cuentas activas: una cuenta desactivada no devuelve fila.
  const { rows } = await pools.api_login.query('SELECT * FROM biblioteca.auth_info($1)', [usuario]);
  const cuenta = rows[0];
  const valida = await bcrypt.compare(contrasena, cuenta ? cuenta.password_hash : HASH_REFERENCIA);

  if (!cuenta || !valida) {
    // El mismo mensaje para usuario inexistente y contraseña incorrecta.
    return res.status(401).json({ error: 'Usuario o contraseña incorrectos' });
  }

  const token = crypto.randomBytes(24).toString('hex');
  const sesion = {
    id_cuenta: cuenta.id_cuenta,
    usuario,
    perfil: cuenta.perfil,
    lector_documento: cuenta.lector_documento,
    id_empleado: cuenta.id_empleado,
  };
  sesiones.set(token, sesion);
  res.json({ token, ...sesion });
});

// Invalida todas las sesiones abiertas de una cuenta. Lo llaman las rutas que desactivan cuentas.
export function purgarSesionesDe(idCuenta) {
  let eliminadas = 0;
  for (const [token, sesion] of sesiones) {
    if (sesion.id_cuenta === idCuenta) {
      sesiones.delete(token);
      eliminadas += 1;
    }
  }
  return eliminadas;
}

// Middleware: exige un token válido y, si se indican perfiles, que el perfil esté entre ellos.
export function requiere(...perfilesPermitidos) {
  return (req, res, next) => {
    const cabecera = req.headers.authorization ?? '';
    const token = cabecera.startsWith('Bearer ') ? cabecera.slice(7) : null;
    const sesion = token ? sesiones.get(token) : undefined;

    if (!sesion) {
      return res.status(401).json({ error: 'Token ausente o sesión inválida' });
    }
    if (perfilesPermitidos.length > 0 && !perfilesPermitidos.includes(sesion.perfil)) {
      return res.status(403).json({ error: 'Su perfil no tiene acceso a este recurso' });
    }

    req.sesion = sesion;
    req.db = pools[sesion.perfil];
    next();
  };
}
