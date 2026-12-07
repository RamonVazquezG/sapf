-- ============================================================================
-- ARCHIVO: AlternativasConsulta2.sql
-- NODO DE EJECUCIÓN: Nodo 2 (PC 2 - Facultad de Medicina)
-- ============================================================================
-- OBJETIVO:
--   Obtener enrollment_number, first_name, last_name, email, session_date y
--   status de todos los alumnos de Medicina en la sesión '2026-12-03' de la
--   materia 'MED-205'.
--
-- PRERREQUISITOS (postgres_fdw en Nodo 2):
--   - Tablas locales en esquema public:
--       students_acad, attendance_records, attendance_sessions,
--       group_subjects, subjects
--   - Tabla foránea apuntando al Nodo 3 (Sede Central):
--       fdw_central.students_admin (id, email, phone, ...)
--
-- NOTA PARA PRUEBAS REALES:
--   Descomenta "EXPLAIN (ANALYZE, BUFFERS, VERBOSE)" antes de cada alternativa
--   para inspeccionar el "Remote SQL" enviado por la VPN Tailscale y comparar
--   tiempos de ejecución y filas transferidas.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 2A (Ingenua):
--   Trae todos los pares (id, email) de students_admin desde Nodo 3 al Nodo 2
--   (forzado con AS MATERIALIZED) y ejecuta el JOIN localmente en Nodo 2.
--   Costo teórico estimado: ~156,000 Bytes (3,000 tuplas x 52 B).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH admin_remoto_completo AS MATERIALIZED (
    SELECT id, email
    FROM fdw_central.students_admin
),
r2_local AS (
    SELECT
        sa.id,
        sa.enrollment_number,
        sa.first_name,
        sa.last_name,
        ase.session_date,
        ar.status
    FROM students_acad sa
    JOIN attendance_records ar   ON ar.student_id = sa.id
    JOIN attendance_sessions ase ON ase.id = ar.session_id
    JOIN group_subjects gs       ON gs.id = ase.group_subject_id
    JOIN subjects sub            ON sub.id = gs.subject_id
    WHERE sub.code = 'MED-205'
      AND ase.session_date = DATE '2026-12-03'
)
SELECT
    r2.enrollment_number,
    r2.first_name,
    r2.last_name,
    adm.email,
    r2.session_date,
    r2.status
FROM r2_local r2
JOIN admin_remoto_completo adm ON adm.id = r2.id
ORDER BY r2.last_name, r2.first_name;


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 2B (Envío de R2 hacia el Nodo 3 / Nested Loop Remoto):
--   Reduce localmente en Nodo 2 (R2) y consulta por cada tupla contra el
--   Nodo 3 (equivalente a mover R2 para ensamblar el resultado y devolverlo).
--   Costo teórico estimado: ~5,160 Bytes (ida R2 + vuelta resultado).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH r2_local AS MATERIALIZED (
    SELECT
        sa.id,
        sa.enrollment_number,
        sa.first_name,
        sa.last_name,
        ase.session_date,
        ar.status
    FROM students_acad sa
    JOIN attendance_records ar   ON ar.student_id = sa.id
    JOIN attendance_sessions ase ON ase.id = ar.session_id
    JOIN group_subjects gs       ON gs.id = ase.group_subject_id
    JOIN subjects sub            ON sub.id = gs.subject_id
    WHERE sub.code = 'MED-205'
      AND ase.session_date = DATE '2026-12-03'
)
SELECT
    r2.enrollment_number,
    r2.first_name,
    r2.last_name,
    adm.email,
    r2.session_date,
    r2.status
FROM r2_local r2
INNER JOIN LATERAL (
    SELECT email
    FROM fdw_central.students_admin sa_rem
    WHERE sa_rem.id = r2.id
) adm ON TRUE
ORDER BY r2.last_name, r2.first_name;


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 2C (ÓPTIMA - Semijunta / Semijoin):
--   1) Ejecuta selecciones y JOINs localmente en Nodo 2 (R2 = 30 tuplas).
--   2) Envía ÚNICAMENTE los 30 UUIDs en un solo lote al Nodo 3 con ANY(...).
--   3) Nodo 3 devuelve únicamente los 30 pares (id, email) para el JOIN final.
--   Costo teórico estimado: ~2,040 Bytes (480 B ida + 1,560 B vuelta).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH r2_local AS MATERIALIZED (
    SELECT
        sa.id,
        sa.enrollment_number,
        sa.first_name,
        sa.last_name,
        ase.session_date,
        ar.status
    FROM students_acad sa
    JOIN attendance_records ar   ON ar.student_id = sa.id
    JOIN attendance_sessions ase ON ase.id = ar.session_id
    JOIN group_subjects gs       ON gs.id = ase.group_subject_id
    JOIN subjects sub            ON sub.id = gs.subject_id
    WHERE sub.code = 'MED-205'
      AND ase.session_date = DATE '2026-12-03'
),
semijoin_nodo3 AS MATERIALIZED (
    SELECT id, email
    FROM fdw_central.students_admin
    WHERE id = ANY (SELECT id FROM r2_local)
)
SELECT
    r2.enrollment_number,
    r2.first_name,
    r2.last_name,
    sj.email,
    r2.session_date,
    r2.status
FROM r2_local r2
JOIN semijoin_nodo3 sj ON sj.id = r2.id
ORDER BY r2.last_name, r2.first_name;
