'use strict';

// Administración de las claves de la API de integración: /api/admin/integraciones
// Solo administradores, y siempre dentro de su propia academia.

const express = require('express');
const requiereRol = require('../middlewares/roles.middleware');
const { idPositivo } = require('../utils/validaciones');
const pool = require('../config/db');
const { consultar } = require('../config/procedimientos');
const integracion = require('../services/integracion-clientes.service');
const externos = require('../services/clientes-externos.service');

const router = express.Router();
router.use(requiereRol('Administrador'));

function sesion(req) {
  return { idAcademia: idPositivo(req.usuario?.idAcademia), idUsuario: idPositivo(req.usuario?.idUsuario) };
}

function responderError(res, error, contexto) {
  if (error instanceof integracion.ErrorIntegracion) {
    return res.status(error.status).json({ code: error.codigo, error: error.message });
  }
  console.error(`Error en ${contexto}:`, error?.code || error?.name || 'Error');
  return res.status(500).json({ error: 'No se pudo completar la operación de integración.' });
}

// POST /api/admin/integraciones — crea un aplicativo y devuelve su clave UNA sola vez.
router.post('/', async (req, res) => {
  const actor = sesion(req);
  if (!actor.idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  try {
    const creado = await integracion.crearConsumidor(actor, req.body);
    return res.status(201).json({
      ...creado,
      aviso: 'Guarda esta clave ahora: no se vuelve a mostrar. Si se pierde, revócala y crea otra.',
    });
  } catch (error) {
    return responderError(res, error, 'POST /api/admin/integraciones');
  }
});

router.get('/', async (req, res) => {
  const { idAcademia } = sesion(req);
  if (!idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  try {
    return res.json({ consumidores: await integracion.listarConsumidores(idAcademia) });
  } catch (error) {
    return responderError(res, error, 'GET /api/admin/integraciones');
  }
});

// --- Clientes traídos desde la API de otro aplicativo ---

// POST /api/admin/integraciones/clientes-externos/sincronizar
router.post('/clientes-externos/sincronizar', async (req, res) => {
  const actor = sesion(req);
  if (!actor.idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  try {
    return res.json(await externos.sincronizar(actor));
  } catch (error) {
    if (error instanceof externos.ErrorClientesExternos) {
      return res.status(error.status).json({ code: error.codigo, error: error.message, ...(error.resumen ? { resumen: error.resumen } : {}) });
    }
    console.error('Error en POST /api/admin/integraciones/clientes-externos/sincronizar:', error?.code || error?.name || 'Error');
    return res.status(500).json({ error: 'No se pudo sincronizar los clientes externos.' });
  }
});

router.get('/clientes-externos', async (req, res) => {
  const { idAcademia } = sesion(req);
  if (!idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  const cursor = req.query.cursor === undefined ? 0 : Number(req.query.cursor);
  const limite = req.query.limite === undefined ? 50 : Number(req.query.limite);
  if (!Number.isSafeInteger(cursor) || cursor < 0 || !Number.isInteger(limite) || limite < 1 || limite > 100) {
    return res.status(400).json({ error: 'cursor o limite no son válidos (limite entre 1 y 100).' });
  }
  try {
    return res.json(await externos.listar(idAcademia, { cursor, limite }));
  } catch (error) {
    return responderError(res, error, 'GET /api/admin/integraciones/clientes-externos');
  }
});

router.get('/clientes-externos/sincronizaciones', async (req, res) => {
  const { idAcademia } = sesion(req);
  if (!idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  try {
    return res.json({ sincronizaciones: await externos.listarSincronizaciones(idAcademia) });
  } catch (error) {
    return responderError(res, error, 'GET /api/admin/integraciones/clientes-externos/sincronizaciones');
  }
});

// GET /api/admin/integraciones/duplicados — alumnos repetidos en AcadeSys,
// clientes repetidos del otro aplicativo y personas presentes en ambas bases.
router.get('/duplicados', async (req, res) => {
  const { idAcademia } = sesion(req);
  if (!idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  try {
    const [filas] = await consultar(pool, 'sp_integracion_reporte_duplicados', [idAcademia]);
    const grupos = {};
    for (const f of filas) {
      (grupos[f.Tipo] ||= []).push({
        documento: f.Documento,
        enAcadeSys: f.EnAcadeSys || null,
        enOtroAplicativo: f.EnOtroAplicativo || null,
        cantidad: Number(f.Cantidad),
      });
    }
    return res.json({
      resumen: {
        dniRepetidosEnAcadeSys: grupos.DNI_REPETIDO_ACADESYS?.length || 0,
        correosRepetidosEnAcadeSys: grupos.CORREO_REPETIDO_ACADESYS?.length || 0,
        documentosRepetidosEnOtroAplicativo: grupos.DOCUMENTO_REPETIDO_OTRO_APLICATIVO?.length || 0,
        personasEnAmbasBases: grupos.EN_AMBAS_BASES?.length || 0,
      },
      detalle: grupos,
    });
  } catch (error) {
    return responderError(res, error, 'GET /api/admin/integraciones/duplicados');
  }
});

router.delete('/:id', async (req, res) => {
  const { idAcademia } = sesion(req);
  const id = idPositivo(req.params.id);
  if (!idAcademia) return res.status(401).json({ error: 'La sesión administrativa no es válida.' });
  if (!id) return res.status(400).json({ error: 'El id no es válido.' });
  try {
    const revocado = await integracion.revocarConsumidor(idAcademia, id);
    if (!revocado) return res.status(404).json({ error: 'No existe un aplicativo activo con ese id en tu academia.' });
    return res.json({ exito: true, mensaje: 'Clave revocada. El aplicativo ya no puede acceder.' });
  } catch (error) {
    return responderError(res, error, 'DELETE /api/admin/integraciones/:id');
  }
});

module.exports = router;
