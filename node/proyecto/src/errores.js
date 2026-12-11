export function manejarErrores(err, req, res, _next) {
  const code = err.code;

  // 23505 duplica una llave y 23503 viola una referencia externa.
  if (code === '23505' || code === '23503') {
    return res.status(409).json({ error: err.detail || 'Conflicto de integridad con datos existentes' });
  }
  if (code === '23514' || code === '23502' || code === '22P02' || code === '22023') {
    return res.status(400).json({ error: err.message || 'Datos de entrada inválidos' });
  }
  if (code === 'P0001') {
    return res.status(422).json({ error: err.message });
  }
  if (code === '42501') {
    return res.status(403).json({ error: 'No tiene permisos en la base de datos para esta operación' });
  }

  console.error('Error interno:', err);
  res.status(500).json({ error: 'Error interno del servidor' });
}
