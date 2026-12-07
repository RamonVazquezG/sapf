-- ============================================================================
-- CONFIGURACIÓN DE POSTGRES_FDW Y CATÁLOGO EN NODO 3 (Sede Central + Derecho)
-- 1. Actualiza las IPs reales de Tailscale en la tabla faculties.
-- 2. Crea fdw_nodo1 (Ingeniería) y fdw_nodo2 (Medicina) para AlternativasConsulta3.sql.
-- 3. Crea las vistas globales global_students y global_professors.
--
-- Uso (reemplazar con las IPs Tailscale reales de los 3 compañeros):
--   docker exec -i sapf_nodo3_central_derecho psql -U postgres -d catalog_db \
--     -v nodo1_ip=100.64.0.1 -v nodo2_ip=100.64.0.2 -v nodo3_ip=100.64.0.3 \
--     -v nodo1_pass=postgres_password -v nodo2_pass=postgres_password < fdw_nodo3.sql
-- ============================================================================

-- 1. Actualizar catálogo global con las IPs reales de Tailscale
UPDATE faculties SET db_host = :'nodo1_ip', db_password = :'nodo1_pass' WHERE id = 'ingenieria';
UPDATE faculties SET db_host = :'nodo2_ip', db_password = :'nodo2_pass' WHERE id = 'medicina';
UPDATE faculties SET db_host = :'nodo3_ip', db_name = 'catalog_db'      WHERE id = 'derecho';

-- 2. Configurar postgres_fdw hacia Nodo 1 (Ingeniería) y Nodo 2 (Medicina)
CREATE EXTENSION IF NOT EXISTS postgres_fdw;

DROP SERVER IF EXISTS srv_nodo1 CASCADE;
CREATE SERVER srv_nodo1 FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host :'nodo1_ip', port '5432', dbname 'faculty_ingenieria_db');

DROP SERVER IF EXISTS srv_nodo2 CASCADE;
CREATE SERVER srv_nodo2 FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host :'nodo2_ip', port '5432', dbname 'faculty_medicina_db');

CREATE USER MAPPING FOR postgres SERVER srv_nodo1
    OPTIONS (user 'postgres', password :'nodo1_pass');
CREATE USER MAPPING FOR postgres SERVER srv_nodo2
    OPTIONS (user 'postgres', password :'nodo2_pass');

DROP SCHEMA IF EXISTS fdw_nodo1 CASCADE;
DROP SCHEMA IF EXISTS fdw_nodo2 CASCADE;
CREATE SCHEMA fdw_nodo1;
CREATE SCHEMA fdw_nodo2;

-- Importar tablas y vista students_acad desde Nodo 1 y Nodo 2
IMPORT FOREIGN SCHEMA public
    LIMIT TO (students_acad, students_academic, professors_academic, attendance_sessions, attendance_records)
    FROM SERVER srv_nodo1 INTO fdw_nodo1;

IMPORT FOREIGN SCHEMA public
    LIMIT TO (students_acad, students_academic, professors_academic, attendance_sessions, attendance_records)
    FROM SERVER srv_nodo2 INTO fdw_nodo2;

-- 3. Vistas globales de reconstrucción híbrida (GCS)
CREATE OR REPLACE VIEW global_students AS
SELECT
    sa.id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name,
    adm.email, adm.phone, adm.address, adm.emergency_contact, sa.created_at
FROM (
    SELECT * FROM fdw_nodo1.students_acad
    UNION ALL
    SELECT * FROM fdw_nodo2.students_acad
    UNION ALL
    SELECT * FROM public.students_acad
) sa
JOIN public.students_admin adm ON sa.id = adm.id;

CREATE OR REPLACE VIEW global_professors AS
SELECT
    pa.id, pa.faculty_id, pa.employee_number, pa.first_name, pa.last_name,
    pc.email, pc.phone, pc.office_location, pa.created_at
FROM (
    SELECT * FROM fdw_nodo1.professors_academic
    UNION ALL
    SELECT * FROM fdw_nodo2.professors_academic
    UNION ALL
    SELECT * FROM public.professors_academic
) pa
JOIN public.professors_contact pc ON pa.id = pc.professor_id;
