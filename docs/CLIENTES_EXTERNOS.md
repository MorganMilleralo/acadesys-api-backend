# Clientes traídos de otro aplicativo

AcadeSys lee los clientes de la API de otro equipo y los guarda en `ClienteExterno`, sin duplicados.
Es el lado consumidor de la integración; el lado que entrega nuestros alumnos está en
`API_INTEGRACION_CLIENTES.md`.

## Contrato que debe cumplir la API externa

El mismo formato que la API de AcadeSys:

```
GET <CLIENTES_EXTERNOS_URL>?limite=100&cursor=<siguienteCursor>
Authorization: Bearer <CLIENTES_EXTERNOS_TOKEN>

{ "datos": [ { "idCliente": "BRB-123", "version": "<sha256 de 64 caracteres>", "nombre": "Juan Pérez",
               "tipo_persona": "NATURAL", "tipo_documento": "DNI", "numero_documento": "71234567",
               "email": "juan@correo.pe", "telefono": "987654321", "direccion": "Av. Lima 123" } ],
  "paginacion": { "hayMas": true, "siguienteCursor": "123" } }
```

- `idCliente` y `nombre` son obligatorios; el resto puede ser `null`. También se aceptan los nombres
  en camelCase (`numeroDocumento`, `correo`, `celular`).
- Sin `version`, AcadeSys calcula la huella de los datos para detectar cambios.

## Comportamiento

| Situación | Resultado |
|---|---|
| Cliente nuevo | Se inserta (`NUEVO`). |
| Mismo `idCliente` y misma versión | No cambia nada (`SIN_CAMBIOS`): repetir la sincronización no duplica. |
| Misma `idCliente`, versión distinta | Se actualizan sus datos (`ACTUALIZADO`). |
| Registro sin `idCliente`/`nombre` o con campos demasiado largos | Se cuenta como inválido; el resto continúa (`PARCIAL`). |
| HTTP 429, 5xx, sin respuesta | Hasta 3 intentos con espera (respeta `Retry-After`). |
| HTTP 401/403 | Error `CLAVE_RECHAZADA`. |
| Cursor repetido, más de 50 páginas o página mayor a 1 MB | Se detiene sin entrar en ciclo. |
| Dos sincronizaciones a la vez | La segunda recibe 409. |

Cada ejecución queda en `SincronizacionExterna` con sus totales y el motivo si falló. Lo guardado antes
de un fallo se conserva. Solo se aceptan URL HTTPS y la clave solo vive en las variables de Render.

## Uso (administrador)

| Método | Ruta |
|---|---|
| POST | `/api/admin/integraciones/clientes-externos/sincronizar` |
| GET | `/api/admin/integraciones/clientes-externos?limite=50&cursor=` |
| GET | `/api/admin/integraciones/clientes-externos/sincronizaciones` |

Variables en Render: `CLIENTES_EXTERNOS_URL`, `CLIENTES_EXTERNOS_TOKEN`, `CLIENTES_EXTERNOS_ORIGEN`
(nombre del aplicativo, por ejemplo `Barbarito`).
