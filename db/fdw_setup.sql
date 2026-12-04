-- ============================================================================
-- CONFIGURACIÓN DE POSTGRES_FDW EN NODO 3 (catalog_db) PARA VISTAS GLOBALES
-- ============================================================================
CREATE EXTENSION IF NOT EXISTS postgres_fdw;

-- Servidores remotos apuntando a las IPs de Tailscale
CREATE SERVER IF NOT EXISTS srv_ingenieria FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '100.64.0.1', port '5432', dbname 'faculty_ingenieria_db');

CREATE SERVER IF NOT EXISTS srv_medicina FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '100.64.0.2', port '5432', dbname 'faculty_medicina_db');

CREATE SERVER IF NOT EXISTS srv_derecho FOREIGN DATA WRAPPER postgres_fdw
    OPTIONS (host '100.64.0.3', port '5432', dbname 'faculty_derecho_db');

-- Mapeo de usuarios (ajustar credenciales en producción)
CREATE USER MAPPING IF NOT EXISTS FOR postgres SERVER srv_ingenieria
    OPTIONS (user 'postgres', password 'postgres_password');
CREATE USER MAPPING IF NOT EXISTS FOR postgres SERVER srv_medicina
    OPTIONS (user 'postgres', password 'postgres_password');
CREATE USER MAPPING IF NOT EXISTS FOR postgres SERVER srv_derecho
    OPTIONS (user 'postgres', password 'postgres_password');

-- Esquemas remotos locales
CREATE SCHEMA IF NOT EXISTS fdw_ingenieria;
CREATE SCHEMA IF NOT EXISTS fdw_medicina;
CREATE SCHEMA IF NOT EXISTS fdw_derecho;

-- Importar tablas fragmentadas de cada nodo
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
