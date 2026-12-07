-- ============================================================================
-- ARCHIVO: AlternativasConsulta1.sql
-- NODO DE EJECUCIÓN: Nodo 1 (PC 1 - Facultad de Ingeniería)
-- ============================================================================
-- OBJETIVO:
--   Obtener first_name, last_name, email y phone de los alumnos de Ingeniería
--   que registraron falta (status = 'AUSENTE') en la materia 'BD-301'.
--
-- PRERREQUISITOS (postgres_fdw en Nodo 1):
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
-- ALTERNATIVA 1A (Ingenua):
--   Trae el fragmento vertical students_admin completo desde Nodo 3 al Nodo 1
--   (forzado con AS MATERIALIZED) y realiza el JOIN localmente.
--   Costo teórico estimado: ~204,000 Bytes (3,000 tuplas x 68 B).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH admin_remoto_completo AS MATERIALIZED (
    SELECT id, email, phone
    FROM fdw_central.students_admin
),
r1_local AS (
    SELECT DISTINCT
        sa.id,
        sa.first_name,
        sa.last_name
    FROM students_acad sa
    JOIN attendance_records ar   ON ar.student_id = sa.id
    JOIN attendance_sessions ase ON ase.id = ar.session_id
    JOIN group_subjects gs       ON gs.id = ase.group_subject_id
    JOIN subjects sub            ON sub.id = gs.subject_id
    WHERE sub.code = 'BD-301'
      AND ar.status = 'AUSENTE'
)
SELECT
    r1.first_name,
    r1.last_name,
    adm.email,
    adm.phone
FROM r1_local r1
JOIN admin_remoto_completo adm ON adm.id = r1.id
ORDER BY r1.last_name, r1.first_name;


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 1B (Envío de R1 completo hacia el Nodo 3 y retorno):
--   Reduce localmente en Nodo 1 (R1 = id, first_name, last_name), pero delega
--   el JOIN con students_admin sin reducir la proyección a solo llaves (envía
--   los atributos de R1 y retorna el resultado ensamblado).
--   Costo teórico estimado: ~5,920 Bytes (ida R1 + vuelta resultado).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH r1_local AS MATERIALIZED (
    SELECT DISTINCT
        sa.id,
        sa.first_name,
        sa.last_name
    FROM students_acad sa
    JOIN attendance_records ar   ON ar.student_id = sa.id
    JOIN attendance_sessions ase ON ase.id = ar.session_id
    JOIN group_subjects gs       ON gs.id = ase.group_subject_id
    JOIN subjects sub            ON sub.id = gs.subject_id
    WHERE sub.code = 'BD-301'
      AND ar.status = 'AUSENTE'
)
SELECT
    r1.first_name,
    r1.last_name,
    adm.email,
    adm.phone
FROM r1_local r1
INNER JOIN LATERAL (
    SELECT email, phone
    FROM fdw_central.students_admin sa_rem
    WHERE sa_rem.id = r1.id
) adm ON TRUE
ORDER BY r1.last_name, r1.first_name;


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 1C (ÓPTIMA - Semijunta / Semijoin):
--   1) Ejecuta filtros y JOINs localmente en Nodo 1 (R1).
--   2) Envía ÚNICAMENTE el arreglo de UUIDs (id) en una sola petición remota
--      al Nodo 3 mediante "WHERE id = ANY(...)".
--   3) Nodo 3 filtra students_admin y devuelve solo las tuplas coincidentes
--      (id, email, phone) al Nodo 1 para el JOIN final local.
--   Costo teórico estimado: ~3,360 Bytes (640 B ida + 2,720 B vuelta).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH r1_local AS MATERIALIZED (
    SELECT DISTINCT
        sa.id,
        sa.first_name,
        sa.last_name
    FROM students_acad sa
    JOIN attendance_records ar   ON ar.student_id = sa.id
    JOIN attendance_sessions ase ON ase.id = ar.session_id
    JOIN group_subjects gs       ON gs.id = ase.group_subject_id
    JOIN subjects sub            ON sub.id = gs.subject_id
    WHERE sub.code = 'BD-301'
      AND ar.status = 'AUSENTE'
),
semijoin_nodo3 AS MATERIALIZED (
    SELECT id, email, phone
    FROM fdw_central.students_admin
    WHERE id = ANY (SELECT id FROM r1_local)
)
SELECT
    r1.first_name,
    r1.last_name,
    sj.email,
    sj.phone
FROM r1_local r1
JOIN semijoin_nodo3 sj ON sj.id = r1.id
ORDER BY r1.last_name, r1.first_name;
