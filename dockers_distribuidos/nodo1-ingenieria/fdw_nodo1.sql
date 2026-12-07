-- ============================================================================
-- CONFIGURACIÓN DE POSTGRES_FDW EN NODO 1 (Ingeniería -> Nodo 3 Sede Central)
-- Habilita fdw_central.students_admin para ejecutar AlternativasConsulta1.sql.
--
-- Uso (reemplazar la IP Tailscale real del Nodo 3):
--   docker exec -i sapf_nodo1_ingenieria psql -U postgres -d faculty_ingenieria_db \
--     -v nodo3_ip=100.64.0.3 -v nodo3_port=5432 -v nodo3_pass=root_password < fdw_nodo1.sql
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS postgres_fdw;

DROP SERVER IF EXISTS srv_central CASCADE;
CREATE SERVER srv_central FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host :'nodo3_ip', port :'nodo3_port', dbname 'catalog_db');

CREATE USER MAPPING FOR postgres SERVER srv_central
    OPTIONS (user 'postgres', password :'nodo3_pass');

DROP SCHEMA IF EXISTS fdw_central CASCADE;
CREATE SCHEMA fdw_central;

-- Importar el fragmento vertical global de alumnos desde el Nodo 3
IMPORT FOREIGN SCHEMA public LIMIT TO (students_admin)
    FROM SERVER srv_central INTO fdw_central;
