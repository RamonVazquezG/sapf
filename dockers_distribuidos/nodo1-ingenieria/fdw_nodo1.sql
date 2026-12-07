-- ============================================================================
-- CONFIGURACIÓN DE POSTGRES_FDW EN NODO 1 (Ingeniería -> Nodo 3 Sede Central)
-- IP Tailscale Nodo 3 (Central + Derecho): 100.99.227.13
-- Habilita fdw_central.students_admin para ejecutar AlternativasConsulta1.sql.
--
-- Uso en PC 1 (100.104.58.102):
--   docker exec -i sapf_nodo1_ingenieria psql -U postgres -d faculty_ingenieria_db < fdw_nodo1.sql
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS postgres_fdw;

DROP SERVER IF EXISTS srv_central CASCADE;
CREATE SERVER srv_central FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '100.99.227.13', port '5432', dbname 'catalog_db');

CREATE USER MAPPING FOR postgres SERVER srv_central
    OPTIONS (user 'postgres', password 'root_password');

DROP SCHEMA IF EXISTS fdw_central CASCADE;
CREATE SCHEMA fdw_central;

-- Importar el fragmento vertical global de alumnos desde el Nodo 3
IMPORT FOREIGN SCHEMA public LIMIT TO (students_admin)
    FROM SERVER srv_central INTO fdw_central;
