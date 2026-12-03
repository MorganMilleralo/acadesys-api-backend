-- Datos de facturación (RUC y empresa) de cada cliente, para emitir FACTURA.
-- Ejecutar UNA vez en defaultdb. Solo crea una tabla nueva: no modifica datos.
-- Son opcionales: un cliente sin RUC sigue recibiendo boleta con su DNI.

CREATE TABLE IF NOT EXISTS DatosFacturacionUsuario (
  IdUsuario INT NOT NULL PRIMARY KEY,
  IdAcademia INT NOT NULL,
  RUC CHAR(11) NOT NULL,
  RazonSocial VARCHAR(150) NOT NULL,
  DireccionFiscal VARCHAR(200) NULL,
  FechaActualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  CONSTRAINT FK_DatosFacturacion_Usuario FOREIGN KEY (IdUsuario) REFERENCES Usuario (IdUsuario),
  -- RUC de SUNAT: 11 dígitos que empiezan en 10 (persona con negocio), 15, 16, 17 o 20 (empresa).
  CONSTRAINT CK_DatosFacturacion_RUC CHECK (RUC REGEXP '^(10|15|16|17|20)[0-9]{9}$'),
  CONSTRAINT CK_DatosFacturacion_RazonSocial CHECK (CHAR_LENGTH(TRIM(RazonSocial)) >= 3),
  KEY IX_DatosFacturacion_RUC (RUC)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
