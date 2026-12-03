-- AcadeSys | Procedimientos almacenados: datos de facturación (RUC y empresa) del cliente

DELIMITER $$

-- DNI y datos de facturación de un usuario de la academia.
DROP PROCEDURE IF EXISTS sp_facturacion_usuario_obtener$$
CREATE PROCEDURE sp_facturacion_usuario_obtener(
  IN p_id_usuario INT,
  IN p_id_academia INT
)
BEGIN
  SELECT u.IdUsuario, u.DNI, f.RUC, f.RazonSocial, f.DireccionFiscal, f.FechaActualizacion
    FROM Usuario u
    LEFT JOIN DatosFacturacionUsuario f ON f.IdUsuario = u.IdUsuario
   WHERE u.IdUsuario = p_id_usuario AND u.IdAcademia = p_id_academia AND u.EstadoRegistro = 1
   LIMIT 1;
END$$

-- Guarda (o reemplaza) el RUC y la empresa. Solo para usuarios de la academia.
DROP PROCEDURE IF EXISTS sp_facturacion_usuario_guardar$$
CREATE PROCEDURE sp_facturacion_usuario_guardar(
  IN p_id_usuario INT,
  IN p_id_academia INT,
  IN p_ruc CHAR(11),
  IN p_razon_social VARCHAR(150),
  IN p_direccion_fiscal VARCHAR(200)
)
BEGIN
  DECLARE v_permitido INT DEFAULT 0;
  SELECT COUNT(*) INTO v_permitido
    FROM Usuario u
   WHERE u.IdUsuario = p_id_usuario AND u.IdAcademia = p_id_academia AND u.EstadoRegistro = 1;
  IF v_permitido > 0 THEN
    INSERT INTO DatosFacturacionUsuario (IdUsuario, IdAcademia, RUC, RazonSocial, DireccionFiscal)
    VALUES (p_id_usuario, p_id_academia, p_ruc, p_razon_social, p_direccion_fiscal)
    ON DUPLICATE KEY UPDATE
      RUC = VALUES(RUC),
      RazonSocial = VALUES(RazonSocial),
      DireccionFiscal = VALUES(DireccionFiscal);
  END IF;
  SELECT IF(v_permitido > 0, 1, 0) AS Permitido;
END$$

-- Quita los datos de facturación (el cliente vuelve a recibir solo boleta).
DROP PROCEDURE IF EXISTS sp_facturacion_usuario_eliminar$$
CREATE PROCEDURE sp_facturacion_usuario_eliminar(
  IN p_id_usuario INT,
  IN p_id_academia INT
)
BEGIN
  DELETE FROM DatosFacturacionUsuario
   WHERE IdUsuario = p_id_usuario AND IdAcademia = p_id_academia;
  SELECT ROW_COUNT() AS affectedRows, LAST_INSERT_ID() AS insertId;
END$$

DELIMITER ;
