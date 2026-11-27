-- AcadeSys | Procedimientos almacenados: Boleta electrónica SUNAT

DELIMITER $$

-- Crea el registro de la boleta de una cuota pagada (si no existe) y lo reserva
-- para emitirlo. Devuelve los datos del comprobante solo si la reserva se logró:
-- así dos procesos no emiten dos boletas para la misma cuota.
DROP PROCEDURE IF EXISTS sp_boletas_reclamar_emision$$
CREATE PROCEDURE sp_boletas_reclamar_emision(
  IN p_id_pago INT,
  IN p_minutos_bloqueo INT,
  IN p_max_intentos INT
)
BEGIN
  DECLARE v_filas INT DEFAULT 0;
  INSERT IGNORE INTO BoletaElectronica (IdPago, IdUsuario, IdAcademia, Monto, Moneda, Estado)
    SELECT p.IdPago, p.IdUsuario, u.IdAcademia, p.Monto, 'PEN', 'PENDIENTE'
    FROM PagosMensualidad p
    INNER JOIN Usuario u ON u.IdUsuario = p.IdUsuario
    WHERE p.IdPago = p_id_pago AND p.Estado = 'Pagado' AND p.EstadoRegistro = 1;
  UPDATE BoletaElectronica
     SET Estado = 'EMITIENDO', Intentos = Intentos + 1, FechaActualizacion = NOW()
   WHERE IdPago = p_id_pago
     AND Intentos < p_max_intentos
     AND (Estado IN ('PENDIENTE', 'ERROR')
          OR (Estado = 'EMITIENDO' AND FechaActualizacion < NOW() - INTERVAL p_minutos_bloqueo MINUTE));
  SET v_filas = ROW_COUNT();
  SELECT b.IdBoleta, b.IdPago, b.IdExterno, b.Monto, b.Moneda, b.Intentos,
         p.Mes, c.Nombre AS Ciclo,
         u.DNI, u.Nombres, u.ApellidoPaterno, u.ApellidoMaterno, u.CorreoElectronico,
         u.CodigoUsuario, d.NumeroDocumento AS BoletaDni, d.Nombre AS BoletaNombre
    FROM BoletaElectronica b
    INNER JOIN PagosMensualidad p ON p.IdPago = b.IdPago
    INNER JOIN Ciclo c ON c.IdCiclo = p.IdCiclo
    INNER JOIN Usuario u ON u.IdUsuario = b.IdUsuario
    LEFT JOIN DatosBoletaPago d ON d.IdPago = b.IdPago
   WHERE b.IdPago = p_id_pago AND v_filas = 1
   LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_guardar_externo$$
CREATE PROCEDURE sp_boletas_guardar_externo(
  IN p_id_boleta BIGINT UNSIGNED,
  IN p_id_externo VARCHAR(40),
  IN p_serie VARCHAR(4),
  IN p_correlativo VARCHAR(10),
  IN p_numero_completo VARCHAR(20)
)
BEGIN
  UPDATE BoletaElectronica
     SET IdExterno = p_id_externo, Serie = p_serie, Correlativo = p_correlativo,
         NumeroCompleto = p_numero_completo, FechaActualizacion = NOW()
   WHERE IdBoleta = p_id_boleta AND Estado = 'EMITIENDO'
     AND (IdExterno IS NULL OR IdExterno = p_id_externo);
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_marcar_emitida$$
CREATE PROCEDURE sp_boletas_marcar_emitida(
  IN p_id_boleta BIGINT UNSIGNED,
  IN p_estado_sunat VARCHAR(40),
  IN p_pdf MEDIUMBLOB,
  IN p_xml MEDIUMBLOB
)
BEGIN
  UPDATE BoletaElectronica
     SET Estado = 'EMITIDA', EstadoSunat = p_estado_sunat, PdfArchivo = p_pdf,
         XmlArchivo = p_xml, MensajeError = NULL,
         FechaEmision = COALESCE(FechaEmision, NOW()), FechaActualizacion = NOW()
   WHERE IdBoleta = p_id_boleta AND Estado = 'EMITIENDO';
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_marcar_error$$
CREATE PROCEDURE sp_boletas_marcar_error(
  IN p_id_boleta BIGINT UNSIGNED,
  IN p_mensaje VARCHAR(500)
)
BEGIN
  UPDATE BoletaElectronica
     SET Estado = 'ERROR', MensajeError = p_mensaje, FechaActualizacion = NOW()
   WHERE IdBoleta = p_id_boleta AND Estado = 'EMITIENDO';
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

-- Cuotas cuya boleta quedó pendiente o con error y aún admite reintentos.
DROP PROCEDURE IF EXISTS sp_boletas_listar_reintentos$$
CREATE PROCEDURE sp_boletas_listar_reintentos(
  IN p_minutos_bloqueo INT,
  IN p_max_intentos INT,
  IN p_limite INT
)
BEGIN
  SELECT IdPago
    FROM BoletaElectronica
   WHERE Intentos < p_max_intentos
     AND (Estado IN ('PENDIENTE', 'ERROR')
          OR (Estado = 'EMITIENDO' AND FechaActualizacion < NOW() - INTERVAL p_minutos_bloqueo MINUTE))
   ORDER BY FechaActualizacion
   LIMIT p_limite;
END$$

-- Administración: solicita (o vuelve a solicitar) la boleta de una cuota pagada
-- de su academia. Reinicia los intentos de una boleta con error.
DROP PROCEDURE IF EXISTS sp_boletas_solicitar_admin$$
CREATE PROCEDURE sp_boletas_solicitar_admin(
  IN p_id_pago INT,
  IN p_id_academia INT
)
BEGIN
  INSERT IGNORE INTO BoletaElectronica (IdPago, IdUsuario, IdAcademia, Monto, Moneda, Estado)
    SELECT p.IdPago, p.IdUsuario, u.IdAcademia, p.Monto, 'PEN', 'PENDIENTE'
    FROM PagosMensualidad p
    INNER JOIN Usuario u ON u.IdUsuario = p.IdUsuario
    WHERE p.IdPago = p_id_pago AND u.IdAcademia = p_id_academia
      AND p.Estado = 'Pagado' AND p.EstadoRegistro = 1;
  UPDATE BoletaElectronica
     SET Intentos = 0, Estado = 'PENDIENTE', FechaActualizacion = NOW()
   WHERE IdPago = p_id_pago AND IdAcademia = p_id_academia AND Estado = 'ERROR';
  SELECT IdBoleta, Estado
    FROM BoletaElectronica
   WHERE IdPago = p_id_pago AND IdAcademia = p_id_academia
   LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_listar_alumno$$
CREATE PROCEDURE sp_boletas_listar_alumno(
  IN p_id_usuario INT,
  IN p_id_academia INT
)
BEGIN
  SELECT IdPago, Estado, NumeroCompleto, EstadoSunat, FechaEmision,
         (PdfArchivo IS NOT NULL) AS TienePdf
    FROM BoletaElectronica
   WHERE IdUsuario = p_id_usuario AND IdAcademia = p_id_academia
   ORDER BY IdPago;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_obtener_archivo_alumno$$
CREATE PROCEDURE sp_boletas_obtener_archivo_alumno(
  IN p_id_pago INT,
  IN p_id_usuario INT,
  IN p_id_academia INT
)
BEGIN
  SELECT IdPago, Estado, NumeroCompleto, PdfArchivo, XmlArchivo
    FROM BoletaElectronica
   WHERE IdPago = p_id_pago AND IdUsuario = p_id_usuario AND IdAcademia = p_id_academia
   LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_obtener_archivo_admin$$
CREATE PROCEDURE sp_boletas_obtener_archivo_admin(
  IN p_id_pago INT,
  IN p_id_academia INT
)
BEGIN
  SELECT IdPago, Estado, NumeroCompleto, PdfArchivo, XmlArchivo
    FROM BoletaElectronica
   WHERE IdPago = p_id_pago AND IdAcademia = p_id_academia
   LIMIT 1;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_obtener_estado_admin$$
CREATE PROCEDURE sp_boletas_obtener_estado_admin(
  IN p_id_pago INT,
  IN p_id_academia INT
)
BEGIN
  SELECT IdPago, Estado, NumeroCompleto, EstadoSunat, MensajeError, Intentos,
         FechaEmision, (PdfArchivo IS NOT NULL) AS TienePdf
    FROM BoletaElectronica
   WHERE IdPago = p_id_pago AND IdAcademia = p_id_academia
   LIMIT 1;
END$$

-- Administración: deja una boleta emitida lista para emitirse de nuevo (por
-- ejemplo, si salió con datos equivocados). La anterior sigue registrada en
-- SUNAT; aquí se reemplaza por la nueva.
DROP PROCEDURE IF EXISTS sp_boletas_preparar_reemision_admin$$
CREATE PROCEDURE sp_boletas_preparar_reemision_admin(
  IN p_id_pago INT,
  IN p_id_academia INT
)
BEGIN
  UPDATE BoletaElectronica
     -- MySQL asigna de izquierda a derecha: el mensaje se arma antes de borrar el número.
     SET MensajeError = CONCAT('Reemisión solicitada; anterior: ', IFNULL(NumeroCompleto, 'sin número')),
         Estado = 'PENDIENTE', Intentos = 0, IdExterno = NULL, Serie = NULL, Correlativo = NULL,
         NumeroCompleto = NULL, EstadoSunat = NULL, PdfArchivo = NULL, XmlArchivo = NULL,
         FechaEmision = NULL, FechaActualizacion = NOW()
   WHERE IdPago = p_id_pago AND IdAcademia = p_id_academia AND Estado IN ('EMITIDA', 'ERROR');
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

-- El alumno indica a nombre de quién sale la boleta de una cuota suya que aún no
-- está pagada. Se puede cambiar hasta que la cuota se pague.
DROP PROCEDURE IF EXISTS sp_boletas_guardar_datos_alumno$$
CREATE PROCEDURE sp_boletas_guardar_datos_alumno(
  IN p_id_pago INT,
  IN p_id_usuario INT,
  IN p_id_academia INT,
  IN p_dni VARCHAR(8),
  IN p_nombre VARCHAR(200)
)
BEGIN
  DECLARE v_permitido INT DEFAULT 0;
  SELECT COUNT(*) INTO v_permitido
    FROM PagosMensualidad p
    INNER JOIN Usuario u ON u.IdUsuario = p.IdUsuario
   WHERE p.IdPago = p_id_pago AND p.IdUsuario = p_id_usuario AND u.IdAcademia = p_id_academia
     AND p.Estado <> 'Pagado' AND p.EstadoRegistro = 1;
  IF v_permitido > 0 THEN
    INSERT INTO DatosBoletaPago (IdPago, IdUsuario, TipoDocumento, NumeroDocumento, Nombre)
    VALUES (p_id_pago, p_id_usuario, '1', p_dni, p_nombre)
    ON DUPLICATE KEY UPDATE
      NumeroDocumento = VALUES(NumeroDocumento),
      Nombre = VALUES(Nombre),
      FechaActualizacion = NOW();
  END IF;
  SELECT IF(v_permitido > 0, 1, 0) AS Permitido;
END$$

DROP PROCEDURE IF EXISTS sp_boletas_obtener_datos_alumno$$
CREATE PROCEDURE sp_boletas_obtener_datos_alumno(
  IN p_id_usuario INT,
  IN p_id_academia INT
)
BEGIN
  -- Datos de la última boleta indicada por el alumno; si no hay, los del alumno.
  SELECT COALESCE(d.NumeroDocumento, u.DNI) AS Dni,
         COALESCE(d.Nombre, TRIM(CONCAT_WS(' ', u.Nombres, u.ApellidoPaterno, u.ApellidoMaterno))) AS Nombre
    FROM Usuario u
    LEFT JOIN DatosBoletaPago d ON d.IdPago = (
      SELECT d2.IdPago FROM DatosBoletaPago d2
       WHERE d2.IdUsuario = u.IdUsuario
       ORDER BY d2.FechaActualizacion DESC, d2.IdPago DESC
       LIMIT 1)
   WHERE u.IdUsuario = p_id_usuario AND u.IdAcademia = p_id_academia
   LIMIT 1;
END$$

DELIMITER ;
