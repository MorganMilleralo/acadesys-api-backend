-- AcadeSys | Procedimientos almacenados: API de integración de clientes

DELIMITER $$

-- Consumidor activo por hash de su clave. Registra el último uso.
DROP PROCEDURE IF EXISTS sp_integracion_autenticar$$
CREATE PROCEDURE sp_integracion_autenticar(
  IN p_clave_hash CHAR(64)
)
BEGIN
  UPDATE IntegracionConsumidor
     SET UltimoUso = NOW()
   WHERE ClaveHash = p_clave_hash AND Activo = 1;
  SELECT IdConsumidor, IdAcademia, Nombre, Prefijo, LimitePorMinuto
    FROM IntegracionConsumidor
   WHERE ClaveHash = p_clave_hash AND Activo = 1
   LIMIT 1;
END$$

-- Clientes (alumnos activos) de la academia, ordenados por IdUsuario para
-- paginar con cursor. Version es la huella de los datos exportados: cambia
-- solo si cambian los datos del cliente.
-- p_solo_pendientes = 1 devuelve solo los que el consumidor no confirmó o
-- cuya versión cambió desde su última confirmación.
DROP PROCEDURE IF EXISTS sp_integracion_listar_clientes$$
CREATE PROCEDURE sp_integracion_listar_clientes(
  IN p_id_consumidor INT,
  IN p_id_academia INT,
  IN p_cursor INT,
  IN p_limite INT,
  IN p_solo_pendientes TINYINT,
  IN p_codigo VARCHAR(50)
)
BEGIN
  SELECT v.*
    FROM (
      SELECT clientes.*,
             SHA2(CONCAT_WS('|', clientes.CodigoUsuario, IFNULL(clientes.DNI, ''), clientes.Nombres,
               IFNULL(clientes.ApellidoPaterno, ''), IFNULL(clientes.ApellidoMaterno, ''),
               IFNULL(LOWER(TRIM(clientes.CorreoElectronico)), ''), IFNULL(clientes.Celular, ''),
               IFNULL(clientes.Ciclos, ''), IFNULL(clientes.RUC, ''), IFNULL(clientes.RazonSocial, ''),
               IFNULL(clientes.DireccionFiscal, '')), 256) AS Version
        FROM (
          SELECT u.IdUsuario, u.CodigoUsuario, u.DNI, u.Nombres, u.ApellidoPaterno, u.ApellidoMaterno,
                 u.CorreoElectronico, u.Celular, u.FechaCreacion,
                 f.RUC, f.RazonSocial, f.DireccionFiscal,
                 (SELECT GROUP_CONCAT(DISTINCT c.Nombre ORDER BY c.Nombre SEPARATOR '||')
                    FROM Matricula m
                    INNER JOIN Ciclo c ON c.IdCiclo = m.IdCiclo
                   WHERE m.IdUsuario = u.IdUsuario AND m.EstadoRegistro = 1) AS Ciclos,
                 e.Version AS VersionConfirmada,
                 e.FechaConfirmacion
            FROM Usuario u
            LEFT JOIN DatosFacturacionUsuario f ON f.IdUsuario = u.IdUsuario
            LEFT JOIN IntegracionEntrega e ON e.IdConsumidor = p_id_consumidor AND e.IdUsuario = u.IdUsuario
           WHERE u.IdAcademia = p_id_academia
             AND u.EstadoRegistro = 1
             AND u.IdUsuario > p_cursor
             AND (p_codigo IS NULL OR u.CodigoUsuario = p_codigo)
             -- Solo clientes con datos validados: DNI de 8 dígitos.
             AND u.DNI REGEXP '^[0-9]{8}$'
             AND EXISTS (SELECT 1
                           FROM Usuario_Perfiles up
                           INNER JOIN perfil p ON p.IdPerfil = up.IdPerfil AND p.EstadoRegistro = 1
                          WHERE up.IdUsuario = u.IdUsuario AND up.EstadoRegistro = 1
                            AND LOWER(TRIM(p.Nombre)) = 'alumno')
        ) clientes
    ) v
   WHERE p_solo_pendientes = 0
      OR v.VersionConfirmada IS NULL
      OR v.VersionConfirmada <> v.Version
   ORDER BY v.IdUsuario
   LIMIT p_limite;
END$$

-- Confirma que el consumidor guardó una versión concreta de un cliente.
-- Idempotente: confirmar dos veces la misma versión no crea duplicados.
-- Solo acepta clientes de la academia del consumidor y con la versión vigente.
DROP PROCEDURE IF EXISTS sp_integracion_confirmar_cliente$$
CREATE PROCEDURE sp_integracion_confirmar_cliente(
  IN p_id_consumidor INT,
  IN p_id_academia INT,
  IN p_codigo VARCHAR(50),
  IN p_version CHAR(64)
)
BEGIN
  DECLARE v_id_usuario INT DEFAULT NULL;
  DECLARE v_version CHAR(64) DEFAULT NULL;
  DECLARE v_resultado VARCHAR(30) DEFAULT 'NO_ENCONTRADO';

  SELECT u.IdUsuario,
         SHA2(CONCAT_WS('|', u.CodigoUsuario, IFNULL(u.DNI, ''), u.Nombres,
             IFNULL(u.ApellidoPaterno, ''), IFNULL(u.ApellidoMaterno, ''),
             IFNULL(LOWER(TRIM(u.CorreoElectronico)), ''), IFNULL(u.Celular, ''),
             IFNULL((SELECT GROUP_CONCAT(DISTINCT c.Nombre ORDER BY c.Nombre SEPARATOR '||')
                       FROM Matricula m
                       INNER JOIN Ciclo c ON c.IdCiclo = m.IdCiclo
                      WHERE m.IdUsuario = u.IdUsuario AND m.EstadoRegistro = 1), ''),
             IFNULL(f.RUC, ''), IFNULL(f.RazonSocial, ''), IFNULL(f.DireccionFiscal, '')), 256)
    INTO v_id_usuario, v_version
    FROM Usuario u
    LEFT JOIN DatosFacturacionUsuario f ON f.IdUsuario = u.IdUsuario
   WHERE u.CodigoUsuario = p_codigo AND u.IdAcademia = p_id_academia AND u.EstadoRegistro = 1
     AND u.DNI REGEXP '^[0-9]{8}$'
     AND EXISTS (SELECT 1
                   FROM Usuario_Perfiles up
                   INNER JOIN perfil p ON p.IdPerfil = up.IdPerfil AND p.EstadoRegistro = 1
                  WHERE up.IdUsuario = u.IdUsuario AND up.EstadoRegistro = 1
                    AND LOWER(TRIM(p.Nombre)) = 'alumno')
   LIMIT 1;

  IF v_id_usuario IS NOT NULL AND v_version <> p_version THEN
    SET v_resultado = 'VERSION_DESACTUALIZADA';
  ELSEIF v_id_usuario IS NOT NULL THEN
    INSERT INTO IntegracionEntrega (IdConsumidor, IdUsuario, Version)
    VALUES (p_id_consumidor, v_id_usuario, p_version)
    ON DUPLICATE KEY UPDATE
      Confirmaciones = Confirmaciones + 1,
      FechaConfirmacion = NOW(),
      Version = VALUES(Version);
    SET v_resultado = IF(ROW_COUNT() = 1, 'NUEVO', 'YA_CONFIRMADO');
  END IF;

  SELECT v_resultado AS Resultado, v_version AS VersionVigente;
END$$

DROP PROCEDURE IF EXISTS sp_integracion_registrar_auditoria$$
CREATE PROCEDURE sp_integracion_registrar_auditoria(
  IN p_id_consumidor INT,
  IN p_id_solicitud CHAR(36),
  IN p_metodo VARCHAR(10),
  IN p_ruta VARCHAR(200),
  IN p_estado_http SMALLINT,
  IN p_codigo VARCHAR(60),
  IN p_registros INT,
  IN p_ip VARCHAR(45),
  IN p_duracion_ms INT
)
BEGIN
  INSERT INTO IntegracionAuditoria (IdConsumidor, IdSolicitud, Metodo, Ruta, EstadoHttp, Codigo, Registros, Ip, DuracionMs)
  VALUES (p_id_consumidor, p_id_solicitud, p_metodo, p_ruta, p_estado_http, p_codigo, p_registros, p_ip, p_duracion_ms);
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

-- Administración de consumidores (solo administradores de la misma academia).
DROP PROCEDURE IF EXISTS sp_integracion_crear_consumidor$$
CREATE PROCEDURE sp_integracion_crear_consumidor(
  IN p_id_academia INT,
  IN p_nombre VARCHAR(100),
  IN p_prefijo VARCHAR(16),
  IN p_clave_hash CHAR(64),
  IN p_limite_por_minuto SMALLINT,
  IN p_usuario_creacion INT
)
BEGIN
  INSERT INTO IntegracionConsumidor (IdAcademia, Nombre, Prefijo, ClaveHash, LimitePorMinuto, UsuarioCreacion)
  VALUES (p_id_academia, p_nombre, p_prefijo, p_clave_hash, p_limite_por_minuto, p_usuario_creacion);
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

DROP PROCEDURE IF EXISTS sp_integracion_listar_consumidores$$
CREATE PROCEDURE sp_integracion_listar_consumidores(
  IN p_id_academia INT
)
BEGIN
  SELECT c.IdConsumidor, c.Nombre, c.Prefijo, c.LimitePorMinuto, c.Activo, c.FechaCreacion,
         c.FechaRevocacion, c.UltimoUso,
         (SELECT COUNT(*) FROM IntegracionEntrega e WHERE e.IdConsumidor = c.IdConsumidor) AS ClientesConfirmados
    FROM IntegracionConsumidor c
   WHERE c.IdAcademia = p_id_academia
   ORDER BY c.IdConsumidor DESC;
END$$

DROP PROCEDURE IF EXISTS sp_integracion_revocar_consumidor$$
CREATE PROCEDURE sp_integracion_revocar_consumidor(
  IN p_id_consumidor INT,
  IN p_id_academia INT
)
BEGIN
  UPDATE IntegracionConsumidor
     SET Activo = 0, FechaRevocacion = NOW()
   WHERE IdConsumidor = p_id_consumidor AND IdAcademia = p_id_academia AND Activo = 1;
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

-- Reporte de duplicados: dentro de AcadeSys y entre AcadeSys y los clientes
-- traídos del otro aplicativo (misma persona en las dos bases, por documento).
DROP PROCEDURE IF EXISTS sp_integracion_reporte_duplicados$$
CREATE PROCEDURE sp_integracion_reporte_duplicados(
  IN p_id_academia INT
)
BEGIN
  SELECT 'DNI_REPETIDO_ACADESYS' AS Tipo, u.DNI AS Documento,
         GROUP_CONCAT(u.CodigoUsuario ORDER BY u.IdUsuario SEPARATOR ', ') AS EnAcadeSys,
         NULL AS EnOtroAplicativo, COUNT(*) AS Cantidad
    FROM Usuario u
   WHERE u.IdAcademia = p_id_academia AND u.DNI IS NOT NULL AND u.EstadoRegistro = 1
   GROUP BY u.DNI HAVING COUNT(*) > 1
  UNION ALL
  SELECT 'CORREO_REPETIDO_ACADESYS', LOWER(TRIM(u.CorreoElectronico)),
         GROUP_CONCAT(u.CodigoUsuario ORDER BY u.IdUsuario SEPARATOR ', '), NULL, COUNT(*)
    FROM Usuario u
   WHERE u.IdAcademia = p_id_academia AND u.CorreoElectronico IS NOT NULL
     AND TRIM(u.CorreoElectronico) <> '' AND u.EstadoRegistro = 1
   GROUP BY LOWER(TRIM(u.CorreoElectronico)) HAVING COUNT(*) > 1
  UNION ALL
  SELECT 'DOCUMENTO_REPETIDO_OTRO_APLICATIVO', c.NumeroDocumento, NULL,
         GROUP_CONCAT(CONCAT(c.Nombre, ' (', c.IdExterno, ')') SEPARATOR ', '), COUNT(*)
    FROM ClienteExterno c
   WHERE c.IdAcademia = p_id_academia AND c.NumeroDocumento IS NOT NULL
   GROUP BY c.Origen, c.NumeroDocumento HAVING COUNT(*) > 1
  UNION ALL
  SELECT 'EN_AMBAS_BASES', u.DNI,
         CONCAT(TRIM(CONCAT_WS(' ', u.Nombres, u.ApellidoPaterno, u.ApellidoMaterno)), ' (', u.CodigoUsuario, ')'),
         CONCAT(c.Nombre, ' (', c.Origen, ' ', c.IdExterno, ')'), 2
    FROM Usuario u
    INNER JOIN ClienteExterno c ON c.IdAcademia = u.IdAcademia AND c.NumeroDocumento = u.DNI
   WHERE u.IdAcademia = p_id_academia AND u.EstadoRegistro = 1
  UNION ALL
  SELECT 'EN_AMBAS_BASES', f.RUC,
         CONCAT(f.RazonSocial, ' (', u.CodigoUsuario, ')'),
         CONCAT(c.Nombre, ' (', c.Origen, ' ', c.IdExterno, ')'), 2
    FROM DatosFacturacionUsuario f
    INNER JOIN Usuario u ON u.IdUsuario = f.IdUsuario AND u.EstadoRegistro = 1
    INNER JOIN ClienteExterno c ON c.IdAcademia = f.IdAcademia AND c.NumeroDocumento = f.RUC
   WHERE f.IdAcademia = p_id_academia
   ORDER BY 1, 2;
END$$

DELIMITER ;
