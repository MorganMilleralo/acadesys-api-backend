'use strict';

// RUC y empresa del cliente: validación tipo SUNAT, permisos y API de integración.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { secuencia, servir } = require('./soporte');
const { rucValido, validarDatosFacturacion } = require('../utils/datos-facturacion');

const ALUMNO = { id: 7, idUsuario: 7, idAcademia: 1, rol: 'Alumno' };
const ADMIN = { id: 1, idUsuario: 1, idAcademia: 1, rol: 'Administrador' };
const fila = (extra = {}) => ({ IdUsuario: 7, DNI: '45678912', RUC: null, RazonSocial: null, DireccionFiscal: null, ...extra });

test('el RUC se valida con el dígito verificador de SUNAT', () => {
  assert.equal(rucValido('20602889620'), true);
  assert.equal(rucValido('20161515648'), true);
  assert.equal(rucValido('20602889621'), false);
  assert.equal(rucValido('30602889620'), false);
  assert.equal(rucValido('2060288962'), false);
});

test('un RUC 10 debe contener el DNI de la persona', () => {
  // 10 + DNI + dígito verificador correcto.
  const ruc10 = (dni) => {
    const suma = ['1', '0', ...dni].reduce((t, d, i) => t + Number(d) * [5, 4, 3, 2, 7, 6, 5, 4, 3, 2][i], 0);
    return `10${dni}${(11 - (suma % 11)) % 10}`;
  };
  const ruc = ruc10('45678912');
  const sinDni = validarDatosFacturacion({ ruc, razonSocial: 'Otra Persona' }, '11111111');
  assert.match(sinDni.error, /debe contener tu DNI/);
  assert.deepEqual(validarDatosFacturacion({ ruc, razonSocial: 'Juan Pérez' }, '45678912').datos.ruc, ruc);
});

test('campos vacíos quitan los datos; datos incompletos se rechazan', () => {
  assert.deepEqual(validarDatosFacturacion({ ruc: '', razonSocial: '' }), { datos: null });
  assert.match(validarDatosFacturacion({ ruc: '20602889620' }).error, /razón social/);
  assert.match(validarDatosFacturacion({ razonSocial: 'Empresa SAC' }).error, /11 dígitos/);
  assert.match(validarDatosFacturacion({ ruc: '20602889620', razonSocial: '<script>' }).error, /no es válida/);
});

test('el alumno guarda su RUC y empresa solo en su propia cuenta', async (t) => {
  const llamar = await servir(t, [['/api', 'facturacion-usuario.routes']], ALUMNO);
  const fin = secuencia([
    { sql: /FROM Usuario u LEFT JOIN DatosFacturacionUsuario/, params: [7, 1], rows: [fila()] },
    { sql: /CALL sp_facturacion_usuario_guardar/,
      params: [7, 1, '20602889620', 'Modas Othniel SAC', null], rows: [{ Permitido: 1 }] },
  ]);
  const r = await llamar('PUT', '/api/usuarios/me/facturacion', { ruc: '20602889620', razonSocial: ' Modas  Othniel SAC ', IdUsuario: 99 });
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { exito: true, tipoComprobante: 'FACTURA', ruc: '20602889620', razonSocial: 'Modas Othniel SAC', direccionFiscal: '' });
  fin();
});

test('un RUC inválido no llega a guardarse', async (t) => {
  const llamar = await servir(t, [['/api', 'facturacion-usuario.routes']], ALUMNO);
  const fin = secuencia([{ sql: /FROM Usuario u LEFT JOIN DatosFacturacionUsuario/, rows: [fila()] }]);
  const r = await llamar('PUT', '/api/usuarios/me/facturacion', { ruc: '20602889621', razonSocial: 'Empresa SAC' });
  assert.equal(r.status, 400);
  assert.equal(r.body.code, 'DATOS_FACTURACION_INVALIDOS');
  fin();
});

test('enviar vacío quita los datos y el cliente vuelve a boleta', async (t) => {
  const llamar = await servir(t, [['/api', 'facturacion-usuario.routes']], ALUMNO);
  const fin = secuencia([
    { sql: /FROM Usuario u LEFT JOIN DatosFacturacionUsuario/, rows: [fila({ RUC: '20602889620', RazonSocial: 'X SAC' })] },
    { sql: /DELETE FROM DatosFacturacionUsuario/, params: [7, 1], rows: { affectedRows: 1 } },
  ]);
  const r = await llamar('PUT', '/api/usuarios/me/facturacion', { ruc: '', razonSocial: '', direccionFiscal: '' });
  assert.equal(r.status, 200);
  assert.equal(r.body.tipoComprobante, 'BOLETA');
  fin();
});

test('solo el administrador edita la facturación de otro usuario', async (t) => {
  const alumno = await servir(t, [['/api', 'facturacion-usuario.routes']], ALUMNO);
  secuencia([]);
  assert.equal((await alumno('PUT', '/api/usuarios/8/facturacion', { ruc: '20602889620', razonSocial: 'X SAC' })).status, 403);

  const admin = await servir(t, [['/api', 'facturacion-usuario.routes']], ADMIN);
  const fin = secuencia([{ sql: /FROM Usuario u LEFT JOIN DatosFacturacionUsuario/, params: [8, 1], rows: [fila({ IdUsuario: 8, RUC: '20602889620', RazonSocial: 'X SAC' })] }]);
  const r = await admin('GET', '/api/usuarios/8/facturacion');
  assert.equal(r.status, 200);
  assert.equal(r.body.ruc, '20602889620');
  fin();
});
