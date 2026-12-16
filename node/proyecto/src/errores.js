// Códigos que las funciones SQL lanzan con ERRCODE propio.
// Su mensaje lo escribió la base a propósito, así que puede mostrarse al cliente.
const MAPA_REGLAS = {
  BP001: 422, // unidad ya prestada
  BP002: 422, // límite de préstamos activos
  BP003: 422, // lector con mora
  BP004: 422, // fecha futura
  BP005: 422, // devolución de préstamo inexistente o ya devuelto
  BP006: 422, // lector inactivo
  BP007: 422, // libro inactivo
  BP008: 404, // entidad no encontrada
};

// Restricciones de la base con un mensaje comprensible para el usuario.
const MENSAJES_RESTRICCION = {
  libro_formato_isbn: 'El ISBN debe tener exactamente 13 dígitos',
  unidad_formato_codigo: 'El código del ejemplar no tiene el formato U-LLL-N',
  unidad_libro_coincide: 'El código del ejemplar no corresponde al libro',
  prestamo_fechas_ok: 'La fecha de devolución no puede ser anterior a la fecha de préstamo',
  cuenta_hash_bcrypt: 'La contraseña no llegó en formato seguro (hash bcrypt)',
};

export function manejarErrores(err, req, res, _next) {
  // Errores al leer el cuerpo de la petición.
  if (err.type === 'entity.parse.failed') {
    return res.status(400).json({ error: 'El cuerpo debe ser JSON válido' });
  }
  if (err.type === 'entity.too.large') {
    return res.status(413).json({ error: 'El cuerpo es demasiado grande' });
  }

  const codigo = err.code;

  if (codigo && MAPA_REGLAS[codigo]) {
    return res.status(MAPA_REGLAS[codigo]).json({ error: err.message, codigo });
  }
  if (codigo === '23505') {
    return res.status(409).json({ error: 'Ya existe un registro con esos datos', codigo });
  }
  if (codigo === '23503') {
    return res.status(422).json({ error: 'Una referencia indicada no existe', codigo });
  }
  // Restricción CHECK: se indica cuál regla no se cumple.
  if (codigo === '23514') {
    const mensaje = MENSAJES_RESTRICCION[err.constraint] ?? 'Algún dato no cumple las reglas de la base de datos';
    return res.status(400).json({ error: mensaje, codigo, regla: err.constraint });
  }
  if (codigo === '23502') {
    return res.status(400).json({ error: `Falta un dato obligatorio (${err.column ?? 'columna desconocida'})`, codigo });
  }
  // 22023: valor inválido lanzado por funciones propias (cantidad de ejemplares, hash, etc.).
  if (codigo === '22023') {
    return res.status(400).json({ error: err.message, codigo });
  }
  if (codigo === '22P02') {
    return res.status(400).json({ error: 'Un número o valor tiene un formato no válido', codigo });
  }
  if (codigo === '42501') {
    return res.status(403).json({ error: 'No tiene permisos para esta operación', codigo });
  }

  // Cualquier otro error: se registra en el servidor y el cliente recibe un mensaje genérico.
  console.error('Error interno:', err);
  res.status(500).json({ error: 'Error interno del servidor' });
}