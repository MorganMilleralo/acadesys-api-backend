-- Datos de la persona que paga una cuota, para emitir la boleta a su nombre.
-- Ejecutar UNA vez en defaultdb. Solo crea una tabla nueva: no modifica datos.

CREATE TABLE IF NOT EXISTS DatosBoletaPago (
  IdPago INT NOT NULL PRIMARY KEY,
  IdUsuario INT NOT NULL,
  TipoDocumento CHAR(1) NOT NULL DEFAULT '1',
  NumeroDocumento VARCHAR(8) NOT NULL,
  Nombre VARCHAR(200) NOT NULL,
  FechaActualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT FK_DatosBoletaPago_Pago FOREIGN KEY (IdPago) REFERENCES PagosMensualidad (IdPago)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
