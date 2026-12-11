import crypto from 'node:crypto';
import bcrypt from 'bcryptjs';
import { Router } from 'express';
import { pools } from './db.js';

// Memoria de sesiones en proceso; el token identifica el perfil autenticado.
const sesiones = new Map();

export const rutasAuth = Router();

/**
 * @openapi
 * /login:
 *   post:
 *     tags: [Autenticación]
 *     summary: Iniciar sesión y obtener token Bearer
 *     requestBody:
 *       required: true
 *       content:
 *         application/json:
 *           schema:
 *             type: object
 *             required: [usuario, contrasena]
 *             properties:
 *               usuario: { type: string, example: "biblio1" }
 *               contrasena: { type: string, example: "biblioteca2026" }
 *     responses:
 *       200: { description: Token de sesión y datos del perfil }
 *       400: { description: Faltan credenciales }
 *       401: { description: Credenciales inválidas }
 */
rutasAuth.post('/login', async (req, res) => {
  const { usuario, contrasena } = req.body ?? {};
  // No se consulta PostgreSQL si la petición no trae ambos datos.
  if (!usuario || !contrasena) {
    return res.status(400).json({ error: 'Debe enviar usuario y contrasena' });
  }

  const { rows } = await pools.api_login.query(
    // Consulta la función segura que devuelve el hash y los datos de perfil.
    'SELECT * FROM biblioteca.auth_info($1)',
    [usuario]
  );

  const cuenta = rows[0];
  // bcrypt evita almacenar o comparar contraseñas en texto plano.
  const valida = cuenta ? await bcrypt.compare(contrasena, cuenta.password_hash) : false;

  if (!valida) {
    return res.status(401).json({ error: 'Usuario o contraseña incorrectos' });
  }

  const token = crypto.randomBytes(24).toString('hex');
  // Conserva solo los datos necesarios para autorización y consultas propias.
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

export function requiere(...perfilesPermitidos) {
  return (req, res, next) => {
    // El cliente debe enviar el token como Bearer en la cabecera Authorization.
    const authHeader = req.headers.authorization ?? '';
    const token = authHeader.startsWith('Bearer ') ? authHeader.slice(7) : null;
    const sesion = token ? sesiones.get(token) : null;

    if (!sesion) {
      return res.status(401).json({ error: 'Token ausente o sesión inválida' });
    }
    // Limita el endpoint al perfil indicado al declarar la ruta.
    if (perfilesPermitidos.length > 0 && !perfilesPermitidos.includes(sesion.perfil)) {
      return res.status(403).json({ error: `El perfil "${sesion.perfil}" no tiene acceso a este recurso` });
    }

    req.sesion = sesion;
    req.db = pools[sesion.perfil];
    next();
  };
}
