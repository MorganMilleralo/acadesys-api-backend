'use strict';

// Validación de los datos de facturación (RUC y empresa) de un cliente.
// SUNAT: el RUC tiene 11 dígitos, empieza en 10, 15, 16, 17 o 20 y su último
// dígito es de verificación (módulo 11). El RUC 10 de una persona contiene su DNI.

const PESOS_RUC = [5, 4, 3, 2, 7, 6, 5, 4, 3, 2];

function rucValido(ruc) {
  const valor = String(ruc ?? '');
  if (!/^(10|15|16|17|20)\d{9}$/.test(valor)) return false;
  const suma = PESOS_RUC.reduce((total, peso, i) => total + peso * Number(valor[i]), 0);
  const digito = (11 - (suma % 11)) % 10;
  return digito === Number(valor[10]);
}

function limpiarTexto(valor, maximo) {
  if (valor === undefined || valor === null) return '';
  if (typeof valor !== 'string') return null;
  const texto = valor.replace(/\s+/g, ' ').trim();
  if (texto.length > maximo) return null;
  if (/[<>{}\u0000-\u001f]/.test(texto)) return null;
  return texto;
}

// Devuelve { datos: { ruc, razonSocial, direccionFiscal } }, { datos: null }
// cuando se envían vacíos (quitar los datos) o { error }.
function validarDatosFacturacion(body, dniUsuario) {
  const entrada = body && typeof body === 'object' ? body : {};
  const ruc = String(entrada.ruc ?? entrada.RUC ?? '').replace(/\s+/g, '');
  const razonSocial = limpiarTexto(entrada.razonSocial ?? entrada.RazonSocial, 150);
  const direccionFiscal = limpiarTexto(entrada.direccionFiscal ?? entrada.DireccionFiscal, 200);

  if (razonSocial === null) return { error: 'La razón social no es válida (máximo 150 caracteres).' };
  if (direccionFiscal === null) return { error: 'La dirección fiscal no es válida (máximo 200 caracteres).' };
  if (!ruc && !razonSocial && !direccionFiscal) return { datos: null };

  if (!/^\d{11}$/.test(ruc)) return { error: 'El RUC debe tener 11 dígitos.' };
  if (!rucValido(ruc)) return { error: 'El RUC no es válido: revisa los dígitos.' };
  if (ruc.startsWith('10') && dniUsuario && ruc.slice(2, 10) !== String(dniUsuario)) {
    return { error: 'Un RUC que empieza en 10 debe contener tu DNI.' };
  }
  if (!razonSocial || razonSocial.length < 3) return { error: 'Ingresa la razón social o el nombre de la empresa.' };
  return { datos: { ruc, razonSocial, direccionFiscal: direccionFiscal || null } };
}

module.exports = { rucValido, validarDatosFacturacion };
