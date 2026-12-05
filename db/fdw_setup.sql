-- ============================================================================
-- CONFIGURACIÓN DE POSTGRES_FDW EN NODO 3 (catalog_db) PARA VISTAS GLOBALES
-- Rama de simulación Docker: IPs de la red virtual sapf_ddbs_net (172.28.0.0/24)
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS postgres_fdw;

-- El tipo enumerado attendance_status debe existir en catalog_db para que
-- IMPORT FOREIGN SCHEMA pueda importar la tabla remota attendance_records.
DO $$ BEGIN
    CREATE TYPE attendance_status AS ENUM ('PRESENTE', 'AUSENTE', 'RETARDO', 'JUSTIFICADO');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- Servidores remotos apuntando a las IPs internas de los contenedores Docker
-- (equivalente a las IPs 100.64.0.x de Tailscale en producción)
CREATE SERVER IF NOT EXISTS srv_ingenieria FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '172.28.0.11', port '5432', dbname 'faculty_ingenieria_db');

CREATE SERVER IF NOT EXISTS srv_medicina FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '172.28.0.12', port '5432', dbname 'faculty_medicina_db');

CREATE SERVER IF NOT EXISTS srv_derecho FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '172.28.0.14', port '5432', dbname 'faculty_derecho_db');

-- Mapeo de usuarios
CREATE USER MAPPING IF NOT EXISTS FOR postgres SERVER srv_ingenieria
    OPTIONS (user 'postgres', password 'postgres_password');
CREATE USER MAPPING IF NOT EXISTS FOR postgres SERVER srv_medicina
    OPTIONS (user 'postgres', password 'postgres_password');
CREATE USER MAPPING IF NOT EXISTS FOR postgres SERVER srv_derecho
    OPTIONS (user 'postgres', password 'postgres_password');

-- Recrear esquemas remotos locales para garantizar idempotencia en IMPORT FOREIGN SCHEMA
DROP SCHEMA IF EXISTS fdw_ingenieria CASCADE;
DROP SCHEMA IF EXISTS fdw_medicina CASCADE;
DROP SCHEMA IF EXISTS fdw_derecho CASCADE;

CREATE SCHEMA fdw_ingenieria;
CREATE SCHEMA fdw_medicina;
CREATE SCHEMA fdw_derecho;

-- Importar tablas fragmentadas de cada nodo remoto
IMPORT FOREIGN SCHEMA public LIMIT TO (students_academic, professors_academic, attendance_sessions, attendance_records)
    FROM SERVER srv_ingenieria INTO fdw_ingenieria;

IMPORT FOREIGN SCHEMA public LIMIT TO (students_academic, professors_academic, attendance_sessions, attendance_records)
    FROM SERVER srv_medicina INTO fdw_medicina;

IMPORT FOREIGN SCHEMA public LIMIT TO (students_academic, professors_academic, attendance_sessions, attendance_records)
    FROM SERVER srv_derecho INTO fdw_derecho;

-- ============================================================================
-- VISTAS GLOBALES DE RECONSTRUCCIÓN (GCS - Global Conceptual Schema)
-- ============================================================================

-- Reconstrucción Híbrida de Alumnos: (UNION de fragmentos horizontales) JOIN (fragmento vertical)
CREATE OR REPLACE VIEW global_students AS
SELECT
    sa.id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name,
    sc.email, sc.phone, sc.address, sc.emergency_contact, sa.created_at
FROM (
    SELECT * FROM fdw_ingenieria.students_academic
    UNION ALL
    SELECT * FROM fdw_medicina.students_academic
    UNION ALL
    SELECT * FROM fdw_derecho.students_academic
) sa
JOIN students_contact sc ON sa.id = sc.student_id;

-- Reconstrucción Híbrida de Profesores
CREATE OR REPLACE VIEW global_professors AS
SELECT
    pa.id, pa.faculty_id, pa.employee_number, pa.first_name, pa.last_name,
    pc.email, pc.phone, pc.office_location, pa.created_at
FROM (
    SELECT * FROM fdw_ingenieria.professors_academic
    UNION ALL
    SELECT * FROM fdw_medicina.professors_academic
    UNION ALL
    SELECT * FROM fdw_derecho.professors_academic
) pa
JOIN professors_contact pc ON pa.id = pc.professor_id;
