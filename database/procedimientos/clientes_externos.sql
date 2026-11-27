-- AcadeSys | Procedimientos almacenados: clientes traídos de otros aplicativos

DELIMITER $$

-- Guarda un cliente externo sin duplicarlo: la clave es (academia, origen, id externo).
-- Si ya existe con la misma versión no cambia nada; si la versión cambió, se actualiza.
DROP PROCEDURE IF EXISTS sp_clientes_externos_guardar$$
CREATE PROCEDURE sp_clientes_externos_guardar(
  IN p_id_academia INT,
  IN p_origen VARCHAR(60),
  IN p_id_externo VARCHAR(120),
  IN p_version CHAR(64),
  IN p_nombre VARCHAR(200),
  IN p_tipo_persona VARCHAR(20),
  IN p_tipo_documento VARCHAR(20),
  IN p_numero_documento VARCHAR(20),
  IN p_email VARCHAR(150),
  IN p_telefono VARCHAR(30),
  IN p_direccion VARCHAR(250)
)
BEGIN
  DECLARE v_version CHAR(64) DEFAULT NULL;
  DECLARE v_resultado VARCHAR(20);

  SELECT Version INTO v_version
    FROM ClienteExterno
   WHERE IdAcademia = p_id_academia AND Origen = p_origen AND IdExterno = p_id_externo
   FOR UPDATE;

  IF v_version IS NULL THEN
    INSERT INTO ClienteExterno (IdAcademia, Origen, IdExterno, Version, Nombre, TipoPersona,
                                TipoDocumento, NumeroDocumento, Email, Telefono, Direccion)
    VALUES (p_id_academia, p_origen, p_id_externo, p_version, p_nombre, p_tipo_persona,
            p_tipo_documento, p_numero_documento, p_email, p_telefono, p_direccion)
    ON DUPLICATE KEY UPDATE IdExterno = IdExterno;
    SET v_resultado = IF(ROW_COUNT() = 1, 'NUEVO', 'SIN_CAMBIOS');
  ELSEIF v_version <> p_version THEN
    UPDATE ClienteExterno
       SET Version = p_version, Nombre = p_nombre, TipoPersona = p_tipo_persona,
           TipoDocumento = p_tipo_documento, NumeroDocumento = p_numero_documento,
           Email = p_email, Telefono = p_telefono, Direccion = p_direccion,
           Actualizaciones = Actualizaciones + 1, FechaActualizacion = NOW()
     WHERE IdAcademia = p_id_academia AND Origen = p_origen AND IdExterno = p_id_externo;
    SET v_resultado = 'ACTUALIZADO';
  ELSE
    SET v_resultado = 'SIN_CAMBIOS';
  END IF;

  SELECT v_resultado AS Resultado;
END$$

DROP PROCEDURE IF EXISTS sp_clientes_externos_iniciar_sincronizacion$$
CREATE PROCEDURE sp_clientes_externos_iniciar_sincronizacion(
  IN p_id_academia INT,
  IN p_origen VARCHAR(60),
  IN p_id_usuario INT
)
BEGIN
  INSERT INTO SincronizacionExterna (IdAcademia, Origen, IdUsuario)
  VALUES (p_id_academia, p_origen, p_id_usuario);
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

DROP PROCEDURE IF EXISTS sp_clientes_externos_finalizar_sincronizacion$$
CREATE PROCEDURE sp_clientes_externos_finalizar_sincronizacion(
  IN p_id_sincronizacion INT,
  IN p_estado VARCHAR(20),
  IN p_paginas INT,
  IN p_recibidos INT,
  IN p_nuevos INT,
  IN p_actualizados INT,
  IN p_sin_cambios INT,
  IN p_invalidos INT,
  IN p_mensaje VARCHAR(500)
)
BEGIN
  UPDATE SincronizacionExterna
     SET Estado = p_estado, Paginas = p_paginas, Recibidos = p_recibidos, Nuevos = p_nuevos,
         Actualizados = p_actualizados, SinCambios = p_sin_cambios, Invalidos = p_invalidos,
         Mensaje = p_mensaje, FechaFin = NOW()
   WHERE IdSincronizacion = p_id_sincronizacion;
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

DROP PROCEDURE IF EXISTS sp_clientes_externos_listar$$
CREATE PROCEDURE sp_clientes_externos_listar(
  IN p_id_academia INT,
  IN p_cursor INT,
  IN p_limite INT
)
BEGIN
  SELECT IdClienteExterno, Origen, IdExterno, Nombre, TipoPersona, TipoDocumento, NumeroDocumento,
         Email, Telefono, Direccion, Actualizaciones, FechaCreacion, FechaActualizacion
    FROM ClienteExterno
   WHERE IdAcademia = p_id_academia AND IdClienteExterno > p_cursor
   ORDER BY IdClienteExterno
   LIMIT p_limite;
END$$

DROP PROCEDURE IF EXISTS sp_clientes_externos_listar_sincronizaciones$$
CREATE PROCEDURE sp_clientes_externos_listar_sincronizaciones(
  IN p_id_academia INT,
  IN p_limite INT
)
BEGIN
  SELECT IdSincronizacion, Origen, IdUsuario, Estado, Paginas, Recibidos, Nuevos, Actualizados,
         SinCambios, Invalidos, Mensaje, FechaInicio, FechaFin
    FROM SincronizacionExterna
   WHERE IdAcademia = p_id_academia
   ORDER BY IdSincronizacion DESC
   LIMIT p_limite;
END$$

DELIMITER ;
