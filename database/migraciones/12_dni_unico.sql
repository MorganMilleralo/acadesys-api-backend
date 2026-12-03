-- DNI obligatorio y único: restricción contra alumnos/usuarios duplicados.
-- Ejecutar en defaultdb. PASO 1 debe devolver 0 filas antes de ejecutar el PASO 2.

-- PASO 1: DNIs inválidos o repetidos que impedirían crear las restricciones.
SELECT 'DNI repetido' AS Problema, DNI, COUNT(*) AS Cuentas, GROUP_CONCAT(CodigoUsuario) AS Codigos
  FROM Usuario WHERE DNI IS NOT NULL AND TRIM(DNI) <> '' GROUP BY DNI HAVING COUNT(*) > 1
UNION ALL
SELECT 'DNI con formato inválido', DNI, 1, CodigoUsuario
  FROM Usuario WHERE DNI IS NOT NULL AND DNI NOT REGEXP '^[0-9]{8}$';

-- PASO 2: los vacíos se guardan como NULL y se crean la clave única y el formato.
UPDATE Usuario SET DNI = NULL WHERE DNI IS NOT NULL AND TRIM(DNI) = '';
ALTER TABLE Usuario
  ADD CONSTRAINT UX_Usuario_DNI UNIQUE (DNI),
  ADD CONSTRAINT CK_Usuario_DNI CHECK (DNI IS NULL OR DNI REGEXP '^[0-9]{8}$');
