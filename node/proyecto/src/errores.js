// Códigos que las funciones SQL lanzan con ERRCODE propio (ver roles.sql y programacion.sql).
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
  // Datos que no cumplen la forma de la columna o una restricción.
  if (['23502', '23514', '22P02', '22023'].includes(codigo)) {
    return res.status(400).json({ error: 'Datos de entrada inválidos', codigo });
  }
  if (codigo === '42501') {
    return res.status(403).json({ error: 'No tiene permisos para esta operación', codigo });
  }

  // Cualquier otro error: se registra en el servidor y el cliente recibe un mensaje genérico.
  console.error('Error interno:', err);
  res.status(500).json({ error: 'Error interno del servidor' });
}
