-- Clientes que AcadeSys trae desde la API de otro aplicativo.
-- Ejecutar UNA vez en defaultdb. Solo crea tablas nuevas: no modifica datos.
-- Después ejecutar database/procedimientos/clientes_externos.sql.

CREATE TABLE IF NOT EXISTS ClienteExterno (
  IdClienteExterno INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  IdAcademia INT NOT NULL,
  Origen VARCHAR(60) NOT NULL,
  IdExterno VARCHAR(120) NOT NULL,
  Version CHAR(64) NOT NULL,
  Nombre VARCHAR(200) NOT NULL,
  TipoPersona VARCHAR(20) NULL,
  TipoDocumento VARCHAR(20) NULL,
  NumeroDocumento VARCHAR(20) NULL,
  Email VARCHAR(150) NULL,
  Telefono VARCHAR(30) NULL,
  Direccion VARCHAR(250) NULL,
  Actualizaciones INT UNSIGNED NOT NULL DEFAULT 0,
  FechaCreacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FechaActualizacion DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY UX_ClienteExterno_Origen (IdAcademia, Origen, IdExterno),
  KEY IX_ClienteExterno_Documento (IdAcademia, NumeroDocumento),
  CONSTRAINT FK_ClienteExterno_Academia FOREIGN KEY (IdAcademia) REFERENCES Academia (IdAcademia)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS SincronizacionExterna (
  IdSincronizacion INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
  IdAcademia INT NOT NULL,
  Origen VARCHAR(60) NOT NULL,
  IdUsuario INT NULL,
  Estado ENUM('EN_CURSO','COMPLETADA','PARCIAL','FALLIDA') NOT NULL DEFAULT 'EN_CURSO',
  Paginas INT UNSIGNED NOT NULL DEFAULT 0,
  Recibidos INT UNSIGNED NOT NULL DEFAULT 0,
  Nuevos INT UNSIGNED NOT NULL DEFAULT 0,
  Actualizados INT UNSIGNED NOT NULL DEFAULT 0,
  SinCambios INT UNSIGNED NOT NULL DEFAULT 0,
  Invalidos INT UNSIGNED NOT NULL DEFAULT 0,
  Mensaje VARCHAR(500) NULL,
  FechaInicio DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  FechaFin DATETIME NULL,
  KEY IX_SincronizacionExterna_Academia (IdAcademia, IdSincronizacion)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

SELECT 'Tablas de clientes externos creadas' AS Resultado;
