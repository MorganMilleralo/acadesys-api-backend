'use strict';

// Datos de facturación (RUC y empresa) del cliente, para emitir FACTURA.
//   GET/PUT /api/usuarios/me/facturacion   -> el propio usuario
//   GET/PUT /api/usuarios/:id/facturacion  -> administrador
// PUT con los campos vacíos quita los datos (el cliente vuelve a recibir boleta).

const express = require('express');
const pool = require('../config/db');
const requiereRol = require('../middlewares/roles.middleware');
const { consultar, ejecutar } = require('../config/procedimientos');
const { validarDatosFacturacion } = require('../utils/datos-facturacion');

const router = express.Router();

const idPositivo = (valor) => {
  if (!/^\d{1,10}$/.test(String(valor ?? ''))) return null;
  const n = Number(valor);
  return Number.isSafeInteger(n) && n > 0 && n <= 2147483647 ? n : null;
};

const sesion = (req) => ({
  idUsuario: idPositivo(req.usuario?.idUsuario ?? req.usuario?.id),
  idAcademia: idPositivo(req.usuario?.idAcademia),
});

function respuesta(fila) {
  const tiene = Boolean(fila?.RUC);
  return {
    tipoComprobante: tiene ? 'FACTURA' : 'BOLETA',
    ruc: tiene ? String(fila.RUC) : '',
    razonSocial: tiene ? String(fila.RazonSocial || '') : '',
    direccionFiscal: tiene ? String(fila.DireccionFiscal || '') : '',
  };
}

async function obtener(res, idUsuario, idAcademia) {
  try {
    const [rows] = await consultar(pool, 'sp_facturacion_usuario_obtener', [idUsuario, idAcademia]);
    if (!rows.length) return res.status(404).json({ error: 'No se encontró el usuario.' });
    return res.json(respuesta(rows[0]));
  } catch (error) {
    if (error?.code === 'ER_NO_SUCH_TABLE' || error?.code === 'ER_SP_DOES_NOT_EXIST') return res.json(respuesta(null));
    console.error('Error al leer datos de facturación:', error?.code || error?.name || 'Error');
    return res.status(500).json({ error: 'No se pudieron cargar los datos de facturación.' });
  }
}

async function guardar(req, res, idUsuario, idAcademia) {
  try {
    const [rows] = await consultar(pool, 'sp_facturacion_usuario_obtener', [idUsuario, idAcademia]);
    if (!rows.length) return res.status(404).json({ error: 'No se encontró el usuario.' });
    const validado = validarDatosFacturacion(req.body, rows[0].DNI);
    if (validado.error) return res.status(400).json({ code: 'DATOS_FACTURACION_INVALIDOS', error: validado.error });

    if (!validado.datos) {
      await ejecutar(pool, 'sp_facturacion_usuario_eliminar', [idUsuario, idAcademia]);
      return res.json({ exito: true, ...respuesta(null) });
    }
    const { ruc, razonSocial, direccionFiscal } = validado.datos;
    const [filas] = await consultar(pool, 'sp_facturacion_usuario_guardar', [idUsuario, idAcademia, ruc, razonSocial, direccionFiscal]);
    if (Number(filas[0]?.Permitido) !== 1) return res.status(404).json({ error: 'No se encontró el usuario.' });
    return res.json({ exito: true, ...respuesta({ RUC: ruc, RazonSocial: razonSocial, DireccionFiscal: direccionFiscal }) });
  } catch (error) {
    if (error?.code === 'ER_CHECK_CONSTRAINT_VIOLATED') {
      return res.status(400).json({ code: 'DATOS_FACTURACION_INVALIDOS', error: 'El RUC o la razón social no son válidos.' });
    }
    console.error('Error al guardar datos de facturación:', error?.code || error?.name || 'Error');
    return res.status(500).json({ error: 'No se pudieron guardar los datos de facturación.' });
  }
}

router.get('/usuarios/me/facturacion', (req, res) => {
  const { idUsuario, idAcademia } = sesion(req);
  if (!idUsuario || !idAcademia) return res.status(401).json({ error: 'Sesión inválida. Inicia sesión nuevamente.' });
  return obtener(res, idUsuario, idAcademia);
});

router.put('/usuarios/me/facturacion', (req, res) => {
  const { idUsuario, idAcademia } = sesion(req);
  if (!idUsuario || !idAcademia) return res.status(401).json({ error: 'Sesión inválida. Inicia sesión nuevamente.' });
  return guardar(req, res, idUsuario, idAcademia);
});

router.get('/usuarios/:id/facturacion', requiereRol('Administrador'), (req, res) => {
  const idUsuario = idPositivo(req.params.id);
  const { idAcademia } = sesion(req);
  if (!idUsuario) return res.status(400).json({ error: 'El IdUsuario no es válido.' });
  if (!idAcademia) return res.status(401).json({ error: 'Sesión inválida. Inicia sesión nuevamente.' });
  return obtener(res, idUsuario, idAcademia);
});

router.put('/usuarios/:id/facturacion', requiereRol('Administrador'), (req, res) => {
  const idUsuario = idPositivo(req.params.id);
  const { idAcademia } = sesion(req);
  if (!idUsuario) return res.status(400).json({ error: 'El IdUsuario no es válido.' });
  if (!idAcademia) return res.status(401).json({ error: 'Sesión inválida. Inicia sesión nuevamente.' });
  return guardar(req, res, idUsuario, idAcademia);
});

module.exports = router;
