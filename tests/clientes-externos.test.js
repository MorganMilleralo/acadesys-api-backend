'use strict';

// Lectura de clientes desde la API de otro aplicativo: sin duplicados,
// actualización por versión, reintentos y errores controlados.
const { test, before, after, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const express = require('express');
const { simular } = require('./soporte');

const TOKEN = 'clave-de-prueba-del-otro-equipo-123456';
const estado = { fallos: 0, clientes: [], estatus: 200, cursorFijo: null };
let servidor;

before(async () => {
  const app = express();
  app.get('/salida/clientes', (req, res) => {
    if (req.get('authorization') !== `Bearer ${TOKEN}`) return res.status(401).json({});
    if (estado.fallos > 0) { estado.fallos -= 1; return res.status(503).set('Retry-After', '0').json({}); }
    if (estado.estatus !== 200) return res.status(estado.estatus).json({});
    const desde = Number(req.query.cursor || 0);
    const pagina = estado.clientes.slice(desde, desde + 2);
    const hayMas = desde + 2 < estado.clientes.length;
    res.json({ datos: pagina, paginacion: { hayMas, siguienteCursor: estado.cursorFijo || (hayMas ? String(desde + 2) : null) } });
  });
  servidor = await new Promise((r) => { const s = app.listen(0, '127.0.0.1', () => r(s)); });
  process.env.CLIENTES_EXTERNOS_URL = `http://127.0.0.1:${servidor.address().port}/salida/clientes`;
  process.env.CLIENTES_EXTERNOS_TOKEN = TOKEN;
  process.env.CLIENTES_EXTERNOS_ORIGEN = 'Barbarito';
});
after(() => new Promise((r) => { servidor.close(r); servidor.closeAllConnections(); }));
beforeEach(() => {
  Object.assign(estado, { fallos: 0, estatus: 200, cursorFijo: null });
  estado.clientes = [
    { idCliente: 'BRB-1', version: 'a'.repeat(64), nombre: 'Juan Pérez', tipo_documento: 'DNI', numero_documento: '71234567' },
    { idCliente: 'BRB-2', version: 'b'.repeat(64), nombre: 'María López', email: 'no-es-correo' },
    { idCliente: 'BRB-3', nombre: 'Sin versión SAC', tipo_persona: 'JURIDICA' },
  ];
});

// Base simulada en memoria que responde como sp_clientes_externos_guardar.
function base() {
  const guardados = new Map();
  const llamadas = [];
  simular((sql, params) => {
    llamadas.push({ sql, params });
    if (/INSERT INTO SincronizacionExterna/.test(sql)) return [{ affectedRows: 1, insertId: 9 }];
    if (/UPDATE SincronizacionExterna/.test(sql)) return [{ affectedRows: 1 }];
    if (/CALL sp_clientes_externos_guardar/.test(sql)) {
      const [, origen, id, version] = params;
      const clave = `${origen}|${id}`;
      const previo = guardados.get(clave);
      guardados.set(clave, { version, params });
      return [[{ Resultado: !previo ? 'NUEVO' : (previo.version === version ? 'SIN_CAMBIOS' : 'ACTUALIZADO') }]];
    }
    throw new Error(`Consulta no prevista: ${sql}`);
  });
  return { guardados, llamadas };
}

test('trae todas las páginas y guarda cada cliente una sola vez aunque se repita la sincronización', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  const { guardados } = base();
  let r = await sincronizar({ idAcademia: 1, idUsuario: 5 });
  assert.equal(r.estado, 'COMPLETADA');
  assert.deepEqual(r.resumen, { paginas: 2, recibidos: 3, nuevos: 3, actualizados: 0, sinCambios: 0, invalidos: 0 });
  r = await sincronizar({ idAcademia: 1, idUsuario: 5 });
  assert.deepEqual(r.resumen, { paginas: 2, recibidos: 3, nuevos: 0, actualizados: 0, sinCambios: 3, invalidos: 0 });
  assert.equal(guardados.size, 3);
  estado.clientes[0] = { ...estado.clientes[0], version: 'c'.repeat(64), nombre: 'Juan Pérez Ruiz' };
  r = await sincronizar({ idAcademia: 1, idUsuario: 5 });
  assert.equal(r.resumen.actualizados, 1);
  const maria = guardados.get('Barbarito|BRB-2').params;
  assert.equal(maria[8], null, 'un correo inválido no se guarda');
});

test('registros inválidos se cuentan sin detener la sincronización', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  base();
  estado.clientes.push({ idCliente: '', nombre: 'sin id' }, { idCliente: 'BRB-9', nombre: 'x'.repeat(300) }, 'texto');
  const r = await sincronizar({ idAcademia: 1 });
  assert.equal(r.estado, 'PARCIAL');
  assert.equal(r.resumen.invalidos, 3);
  assert.equal(r.resumen.nuevos, 3);
  assert.equal(r.errores.length, 3);
});

test('reintenta cuando la API externa responde 503 y termina bien', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  base();
  estado.fallos = 2;
  const r = await sincronizar({ idAcademia: 1 });
  assert.equal(r.estado, 'COMPLETADA');
});

test('una clave rechazada o una API caída terminan en error controlado y quedan registrados', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  const { llamadas } = base();
  process.env.CLIENTES_EXTERNOS_TOKEN = 'otra-clave-que-no-sirve-1234567890';
  try {
    await assert.rejects(sincronizar({ idAcademia: 1 }), (e) => e.codigo === 'CLAVE_RECHAZADA' && e.status === 502);
  } finally {
    process.env.CLIENTES_EXTERNOS_TOKEN = TOKEN;
  }
  estado.estatus = 404;
  await assert.rejects(sincronizar({ idAcademia: 1 }), (e) => e.codigo === 'API_EXTERNA_ERROR');
  const finales = llamadas.filter((l) => /UPDATE SincronizacionExterna/.test(l.sql));
  assert.ok(finales.every((l) => l.params.includes('FALLIDA')));
});

test('no entra en ciclo si la API repite el cursor', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  base();
  estado.cursorFijo = '0';
  await assert.rejects(sincronizar({ idAcademia: 1 }), (e) => e.codigo === 'CURSOR_REPETIDO');
});

test('sin configuración responde 503 sin llamar a la base', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  const { llamadas } = base();
  const url = process.env.CLIENTES_EXTERNOS_URL;
  delete process.env.CLIENTES_EXTERNOS_URL;
  try {
    await assert.rejects(sincronizar({ idAcademia: 1 }), (e) => e.codigo === 'CLIENTES_EXTERNOS_NO_CONFIGURADO' && e.status === 503);
  } finally {
    process.env.CLIENTES_EXTERNOS_URL = url;
  }
  assert.equal(llamadas.length, 0);
});

test('dos sincronizaciones a la vez: la segunda recibe 409', async () => {
  const { sincronizar } = require('../services/clientes-externos.service');
  base();
  const primera = sincronizar({ idAcademia: 1 });
  await assert.rejects(sincronizar({ idAcademia: 1 }), (e) => e.codigo === 'SINCRONIZACION_EN_CURSO' && e.status === 409);
  await primera;
});
