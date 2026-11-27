'use strict';

// Trae los clientes de la API de otro aplicativo y los guarda en ClienteExterno
// sin duplicarlos. Contrato esperado (el mismo formato que la API de AcadeSys):
//   GET <CLIENTES_EXTERNOS_URL>?limite=100&cursor=<siguienteCursor>
//   Authorization: Bearer <CLIENTES_EXTERNOS_TOKEN>
//   { "datos": [ { "idCliente", "version", "nombre", ... } ],
//     "paginacion": { "hayMas": true, "siguienteCursor": "123" } }

const crypto = require('node:crypto');
const pool = require('../config/db');
const { consultar, ejecutar } = require('../config/procedimientos');

const LIMITE_PAGINA = 100;
const PAGINAS_MAXIMAS = 50;
const BYTES_MAXIMOS = 1024 * 1024;
const INTENTOS = 3;

let enCurso = false;

class ErrorClientesExternos extends Error {
  constructor(status, codigo, mensaje, { reintentable = false, espera } = {}) {
    super(mensaje);
    this.name = 'ErrorClientesExternos';
    this.status = status;
    this.codigo = codigo;
    this.reintentable = reintentable;
    if (espera) this.espera = espera;
  }
}

function configuracion() {
  const url = String(process.env.CLIENTES_EXTERNOS_URL || '').trim();
  const token = String(process.env.CLIENTES_EXTERNOS_TOKEN || '').trim();
  const origen = String(process.env.CLIENTES_EXTERNOS_ORIGEN || '').trim() || 'Aplicativo externo';
  if (!url || !token) {
    throw new ErrorClientesExternos(503, 'CLIENTES_EXTERNOS_NO_CONFIGURADO',
      'Falta configurar CLIENTES_EXTERNOS_URL y CLIENTES_EXTERNOS_TOKEN en el servidor.');
  }
  let destino;
  try {
    destino = new URL(url);
  } catch {
    throw new ErrorClientesExternos(503, 'CLIENTES_EXTERNOS_URL_INVALIDA', 'CLIENTES_EXTERNOS_URL no es una URL válida.');
  }
  const local = ['localhost', '127.0.0.1'].includes(destino.hostname) && process.env.NODE_ENV !== 'production';
  if ((destino.protocol !== 'https:' && !local) || destino.username || destino.password) {
    throw new ErrorClientesExternos(503, 'CLIENTES_EXTERNOS_URL_INVALIDA', 'CLIENTES_EXTERNOS_URL debe usar HTTPS y no llevar usuario ni clave.');
  }
  return { destino, token, origen: origen.slice(0, 60), timeoutMs: Number(process.env.CLIENTES_EXTERNOS_TIMEOUT_MS) || 60000 };
}

function esperar(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function leerCuerpo(respuesta) {
  const largo = Number(respuesta.headers.get('content-length'));
  if (largo > BYTES_MAXIMOS) throw new ErrorClientesExternos(502, 'RESPUESTA_DEMASIADO_GRANDE', 'La API externa devolvió una página demasiado grande.');
  const texto = await respuesta.text();
  if (Buffer.byteLength(texto) > BYTES_MAXIMOS) throw new ErrorClientesExternos(502, 'RESPUESTA_DEMASIADO_GRANDE', 'La API externa devolvió una página demasiado grande.');
  try {
    return JSON.parse(texto);
  } catch {
    throw new ErrorClientesExternos(502, 'RESPUESTA_NO_JSON', 'La API externa no devolvió JSON válido.');
  }
}

async function pedirPagina(config, cursor) {
  const url = new URL(config.destino);
  url.searchParams.set('limite', String(LIMITE_PAGINA));
  if (cursor) url.searchParams.set('cursor', cursor);
  else url.searchParams.delete('cursor');

  let ultimoError;
  for (let intento = 1; intento <= INTENTOS; intento += 1) {
    const controlador = new AbortController();
    const temporizador = setTimeout(() => controlador.abort(), config.timeoutMs);
    try {
      const r = await fetch(url, {
        headers: { Accept: 'application/json', Authorization: `Bearer ${config.token}` },
        redirect: 'error',
        signal: controlador.signal,
      });
      if (r.status === 401 || r.status === 403) {
        throw new ErrorClientesExternos(502, 'CLAVE_RECHAZADA', 'La API externa rechazó la clave. Revisa CLIENTES_EXTERNOS_TOKEN.');
      }
      if (r.status === 429 || r.status >= 500) {
        const espera = Math.min(Number(r.headers.get('retry-after')) || 2 ** intento, 30);
        throw new ErrorClientesExternos(502, 'API_EXTERNA_NO_DISPONIBLE', `La API externa respondió HTTP ${r.status}.`, { reintentable: true, espera });
      }
      if (!r.ok) throw new ErrorClientesExternos(502, 'API_EXTERNA_ERROR', `La API externa respondió HTTP ${r.status}.`);
      return await leerCuerpo(r);
    } catch (error) {
      ultimoError = error instanceof ErrorClientesExternos
        ? error
        : new ErrorClientesExternos(502, 'API_EXTERNA_SIN_RESPUESTA', error?.name === 'AbortError'
          ? 'La API externa no respondió a tiempo.'
          : 'No se pudo conectar con la API externa.', { reintentable: true });
      if (!ultimoError.reintentable || intento === INTENTOS) throw ultimoError;
      await esperar((ultimoError.espera || 2 ** intento) * 1000);
    } finally {
      clearTimeout(temporizador);
    }
  }
  throw ultimoError;
}

function leerPagina(cuerpo) {
  const lista = Array.isArray(cuerpo?.datos) ? cuerpo.datos : (Array.isArray(cuerpo?.data) ? cuerpo.data : null);
  if (!lista) throw new ErrorClientesExternos(502, 'FORMATO_INVALIDO', 'La respuesta de la API externa no incluye la lista "datos".');
  if (lista.length > LIMITE_PAGINA) throw new ErrorClientesExternos(502, 'FORMATO_INVALIDO', `La API externa devolvió más de ${LIMITE_PAGINA} clientes en una página.`);
  const p = cuerpo.paginacion || {};
  let cursor = null;
  if (p.hayMas === true) {
    cursor = p.siguienteCursor === undefined || p.siguienteCursor === null ? '' : String(p.siguienteCursor);
    if (!cursor || cursor.length > 200) {
      throw new ErrorClientesExternos(502, 'FORMATO_INVALIDO', 'La API externa indica que hay más páginas pero no envió un cursor válido.');
    }
  }
  return { lista, cursor };
}

function texto(valor, maximo) {
  if (valor === undefined || valor === null) return null;
  if (typeof valor !== 'string' && typeof valor !== 'number') return undefined;
  const t = String(valor).replace(/[\u0000-\u001f\u007f]/g, ' ').trim();
  if (!t) return null;
  return t.length > maximo ? undefined : t;
}

function campo(fila, ...nombres) {
  for (const n of nombres) if (fila[n] !== undefined) return fila[n];
  return undefined;
}

// Valida y normaliza un cliente externo. Devuelve null si no es válido.
function normalizar(fila) {
  if (!fila || typeof fila !== 'object' || Array.isArray(fila)) return null;
  const idExterno = texto(campo(fila, 'idCliente', 'id_cliente', 'id'), 120);
  const nombre = texto(campo(fila, 'nombre', 'nombreCompleto', 'razon_social'), 200);
  if (!idExterno || !nombre) return null;
  const cliente = {
    idExterno,
    nombre,
    tipoPersona: texto(campo(fila, 'tipo_persona', 'tipoPersona'), 20),
    tipoDocumento: texto(campo(fila, 'tipo_documento', 'tipoDocumento'), 20),
    numeroDocumento: texto(campo(fila, 'numero_documento', 'numeroDocumento'), 20),
    email: texto(campo(fila, 'email', 'correo'), 150),
    telefono: texto(campo(fila, 'telefono', 'celular'), 30),
    direccion: texto(campo(fila, 'direccion'), 250),
  };
  if (Object.values(cliente).some((v) => v === undefined)) return null;
  if (cliente.email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(cliente.email)) cliente.email = null;
  const version = texto(fila.version, 64);
  cliente.version = version && /^[0-9a-fA-F]{64}$/.test(version)
    ? version.toLowerCase()
    // Sin versión, la huella de los datos permite detectar cambios igualmente.
    : crypto.createHash('sha256').update(JSON.stringify(cliente)).digest('hex');
  return cliente;
}

async function sincronizar({ idAcademia, idUsuario }) {
  const config = configuracion();
  if (enCurso) throw new ErrorClientesExternos(409, 'SINCRONIZACION_EN_CURSO', 'Ya hay una sincronización en curso. Espera a que termine.');
  enCurso = true;
  const resumen = { paginas: 0, recibidos: 0, nuevos: 0, actualizados: 0, sinCambios: 0, invalidos: 0 };
  const errores = [];
  let idSincronizacion = null;
  try {
    const [inicio] = await ejecutar(pool, 'sp_clientes_externos_iniciar_sincronizacion', [idAcademia, config.origen, idUsuario || null]);
    idSincronizacion = Number(inicio.insertId);
    let cursor = null;
    const vistos = new Set();
    do {
      if (resumen.paginas >= PAGINAS_MAXIMAS) {
        throw new ErrorClientesExternos(502, 'DEMASIADAS_PAGINAS', `Se detuvo tras ${PAGINAS_MAXIMAS} páginas.`);
      }
      const { lista, cursor: siguiente } = leerPagina(await pedirPagina(config, cursor));
      if (siguiente && vistos.has(siguiente)) {
        throw new ErrorClientesExternos(502, 'CURSOR_REPETIDO', 'La API externa repitió un cursor; se detuvo para no entrar en un ciclo.');
      }
      if (siguiente) vistos.add(siguiente);
      resumen.paginas += 1;
      for (const [indice, fila] of lista.entries()) {
        resumen.recibidos += 1;
        const c = normalizar(fila);
        if (!c) {
          resumen.invalidos += 1;
          if (errores.length < 20) errores.push({ pagina: resumen.paginas, fila: indice + 1, error: 'Falta idCliente o nombre, o un campo es demasiado largo.' });
          continue;
        }
        const [filas] = await consultar(pool, 'sp_clientes_externos_guardar', [
          idAcademia, config.origen, c.idExterno, c.version, c.nombre, c.tipoPersona,
          c.tipoDocumento, c.numeroDocumento, c.email, c.telefono, c.direccion,
        ]);
        const resultado = filas[0]?.Resultado;
        if (resultado === 'NUEVO') resumen.nuevos += 1;
        else if (resultado === 'ACTUALIZADO') resumen.actualizados += 1;
        else resumen.sinCambios += 1;
      }
      cursor = siguiente;
    } while (cursor);
    const estado = resumen.invalidos ? 'PARCIAL' : 'COMPLETADA';
    await ejecutar(pool, 'sp_clientes_externos_finalizar_sincronizacion', [
      idSincronizacion, estado, resumen.paginas, resumen.recibidos, resumen.nuevos,
      resumen.actualizados, resumen.sinCambios, resumen.invalidos, null,
    ]);
    return { idSincronizacion, origen: config.origen, estado, resumen, errores };
  } catch (error) {
    if (idSincronizacion) {
      // Lo guardado antes del fallo se conserva: la próxima vez solo cambia lo nuevo.
      await ejecutar(pool, 'sp_clientes_externos_finalizar_sincronizacion', [
        idSincronizacion, 'FALLIDA', resumen.paginas, resumen.recibidos, resumen.nuevos,
        resumen.actualizados, resumen.sinCambios, resumen.invalidos,
        String(error?.message || 'Error').slice(0, 480),
      ]).catch(() => {});
    }
    if (error instanceof ErrorClientesExternos) error.resumen = resumen;
    throw error;
  } finally {
    enCurso = false;
  }
}

function fechaIso(v) {
  return v ? new Date(v).toISOString() : null;
}

async function listar(idAcademia, { cursor = 0, limite = 50 } = {}) {
  const [filas] = await consultar(pool, 'sp_clientes_externos_listar', [idAcademia, cursor, limite + 1]);
  const pagina = filas.slice(0, limite);
  return {
    clientes: pagina.map((f) => ({
      id: Number(f.IdClienteExterno),
      origen: f.Origen,
      idExterno: f.IdExterno,
      nombre: f.Nombre,
      tipoPersona: f.TipoPersona,
      tipoDocumento: f.TipoDocumento,
      numeroDocumento: f.NumeroDocumento,
      email: f.Email,
      telefono: f.Telefono,
      direccion: f.Direccion,
      actualizaciones: Number(f.Actualizaciones),
      fechaCreacion: fechaIso(f.FechaCreacion),
      fechaActualizacion: fechaIso(f.FechaActualizacion),
    })),
    paginacion: {
      hayMas: filas.length > limite,
      siguienteCursor: filas.length > limite ? String(pagina[pagina.length - 1].IdClienteExterno) : null,
    },
  };
}

async function listarSincronizaciones(idAcademia, limite = 20) {
  const [filas] = await consultar(pool, 'sp_clientes_externos_listar_sincronizaciones', [idAcademia, limite]);
  return filas.map((f) => ({
    id: Number(f.IdSincronizacion),
    origen: f.Origen,
    estado: f.Estado,
    paginas: Number(f.Paginas),
    recibidos: Number(f.Recibidos),
    nuevos: Number(f.Nuevos),
    actualizados: Number(f.Actualizados),
    sinCambios: Number(f.SinCambios),
    invalidos: Number(f.Invalidos),
    mensaje: f.Mensaje,
    inicio: fechaIso(f.FechaInicio),
    fin: fechaIso(f.FechaFin),
  }));
}

module.exports = { ErrorClientesExternos, normalizar, sincronizar, listar, listarSincronizaciones };
