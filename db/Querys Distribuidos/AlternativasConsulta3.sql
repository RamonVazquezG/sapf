-- ============================================================================
-- ARCHIVO: AlternativasConsulta3.sql
-- NODO DE EJECUCIÓN: Nodo 3 (PC 3 - Sede Central / Rectoría + Facultad 3)
-- ============================================================================
-- OBJETIVO:
--   Reporte global de todas las inasistencias (status = 'AUSENTE') del día
--   '2026-12-03' en las 3 facultades, mostrando faculty_id, first_name,
--   last_name y email.
--
-- PRERREQUISITOS (postgres_fdw en Nodo 3):
--   - Tablas locales en esquema public:
--       students_admin (fragmento vertical global)
--       students_acad, attendance_sessions, attendance_records (Facultad 3)
--   - Tablas foráneas apuntando al Nodo 1 (Ingeniería):
--       fdw_nodo1.students_acad, fdw_nodo1.attendance_sessions,
--       fdw_nodo1.attendance_records
--   - Tablas foráneas apuntando al Nodo 2 (Medicina):
--       fdw_nodo2.students_acad, fdw_nodo2.attendance_sessions,
--       fdw_nodo2.attendance_records
--
-- NOTA PARA PRUEBAS REALES:
--   Descomenta "EXPLAIN (ANALYZE, BUFFERS, VERBOSE)" antes de cada alternativa
--   para inspeccionar el "Remote SQL" enviado a Nodo 1 y Nodo 2 por Tailscale.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 3A (Ingenua - Sin reducción en nodos remotos):
--   Trae las tablas completas de asistencia y alumnos desde Nodo 1 y Nodo 2
--   hacia el Nodo 3 (forzado con AS MATERIALIZED sin WHERE), realiza la unión
--   global y aplica los filtros de fecha y estatus recién al final en Nodo 3.
--   Costo teórico estimado: ~4,136,000 Bytes.
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH all_attendance_records AS MATERIALIZED (
    SELECT session_id, student_id, status FROM fdw_nodo1.attendance_records
    UNION ALL
    SELECT session_id, student_id, status FROM fdw_nodo2.attendance_records
    UNION ALL
    SELECT session_id, student_id, status FROM public.attendance_records
),
all_attendance_sessions AS MATERIALIZED (
    SELECT id, session_date FROM fdw_nodo1.attendance_sessions
    UNION ALL
    SELECT id, session_date FROM fdw_nodo2.attendance_sessions
    UNION ALL
    SELECT id, session_date FROM public.attendance_sessions
),
all_students_acad AS MATERIALIZED (
    SELECT id, faculty_id, first_name, last_name FROM fdw_nodo1.students_acad
    UNION ALL
    SELECT id, faculty_id, first_name, last_name FROM fdw_nodo2.students_acad
    UNION ALL
    SELECT id, faculty_id, first_name, last_name FROM public.students_acad
)
SELECT
    sa.faculty_id,
    sa.first_name,
    sa.last_name,
    adm.email
FROM all_students_acad sa
JOIN all_attendance_records ar   ON ar.student_id = sa.id
JOIN all_attendance_sessions ase ON ase.id = ar.session_id
JOIN public.students_admin adm   ON adm.id = sa.id
WHERE ase.session_date = DATE '2026-12-03'
  AND ar.status = 'AUSENTE'
ORDER BY sa.faculty_id, sa.last_name, sa.first_name;


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 3B (Replicar / Unir students_admin antes de consolidar):
--   Simula el plan donde cada rama (Nodo 1, Nodo 2, Nodo 3) cruza sus datos
--   contra la proyección completa de students_admin antes de realizar la
--   unión final, multiplicando el tráfico/trabajo de cruce por cada facultad.
--   Costo teórico estimado: ~315,960 Bytes.
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH admin_proyectado AS MATERIALIZED (
    SELECT id, email
    FROM public.students_admin
),
rama_nodo1 AS (
    SELECT sa.faculty_id, sa.first_name, sa.last_name, adm.email
    FROM fdw_nodo1.students_acad sa
    JOIN fdw_nodo1.attendance_records ar   ON ar.student_id = sa.id
    JOIN fdw_nodo1.attendance_sessions ase ON ase.id = ar.session_id
    JOIN admin_proyectado adm              ON adm.id = sa.id
    WHERE ase.session_date = DATE '2026-12-03'
      AND ar.status = 'AUSENTE'
),
rama_nodo2 AS (
    SELECT sa.faculty_id, sa.first_name, sa.last_name, adm.email
    FROM fdw_nodo2.students_acad sa
    JOIN fdw_nodo2.attendance_records ar   ON ar.student_id = sa.id
    JOIN fdw_nodo2.attendance_sessions ase ON ase.id = ar.session_id
    JOIN admin_proyectado adm              ON adm.id = sa.id
    WHERE ase.session_date = DATE '2026-12-03'
      AND ar.status = 'AUSENTE'
),
rama_nodo3 AS (
    SELECT sa.faculty_id, sa.first_name, sa.last_name, adm.email
    FROM public.students_acad sa
    JOIN public.attendance_records ar   ON ar.student_id = sa.id
    JOIN public.attendance_sessions ase ON ase.id = ar.session_id
    JOIN admin_proyectado adm           ON adm.id = sa.id
    WHERE ase.session_date = DATE '2026-12-03'
      AND ar.status = 'AUSENTE'
)
SELECT * FROM rama_nodo1
UNION ALL
SELECT * FROM rama_nodo2
UNION ALL
SELECT * FROM rama_nodo3
ORDER BY faculty_id, last_name, first_name;


-- ----------------------------------------------------------------------------
-- ALTERNATIVA 3C (ÓPTIMA - Reducción local en cada nodo + Unión + Join final):
--   1) Empuja las selecciones (fecha y estatus) y el JOIN interno hacia cada
--      nodo remoto (postgres_fdw ejecuta el JOIN completo en Nodo 1 y Nodo 2).
--   2) Nodo 1 y Nodo 2 envían únicamente las tuplas reducidas
--      (student_id, faculty_id, first_name, last_name) al Nodo 3.
--   3) Nodo 3 hace UNION ALL con sus faltas locales (0 B de red) y realiza un
--      único JOIN local contra public.students_admin.
--   Costo teórico estimado: ~3,060 Bytes (1,700 B Nodo 1 + 1,360 B Nodo 2).
-- ----------------------------------------------------------------------------
-- EXPLAIN (ANALYZE, BUFFERS, VERBOSE)
WITH faltas_nodo1 AS (
    SELECT sa.id AS student_id, sa.faculty_id, sa.first_name, sa.last_name
    FROM fdw_nodo1.attendance_sessions ase
    JOIN fdw_nodo1.attendance_records ar ON ar.session_id = ase.id
    JOIN fdw_nodo1.students_acad sa      ON sa.id = ar.student_id
    WHERE ase.session_date = DATE '2026-12-03'
      AND ar.status = 'AUSENTE'
),
faltas_nodo2 AS (
    SELECT sa.id AS student_id, sa.faculty_id, sa.first_name, sa.last_name
    FROM fdw_nodo2.attendance_sessions ase
    JOIN fdw_nodo2.attendance_records ar ON ar.session_id = ase.id
    JOIN fdw_nodo2.students_acad sa      ON sa.id = ar.student_id
    WHERE ase.session_date = DATE '2026-12-03'
      AND ar.status = 'AUSENTE'
),
faltas_nodo3_local AS (
    SELECT sa.id AS student_id, sa.faculty_id, sa.first_name, sa.last_name
    FROM public.attendance_sessions ase
    JOIN public.attendance_records ar ON ar.session_id = ase.id
    JOIN public.students_acad sa      ON sa.id = ar.student_id
    WHERE ase.session_date = DATE '2026-12-03'
      AND ar.status = 'AUSENTE'
),
union_faltas AS (
    SELECT * FROM faltas_nodo1
    UNION ALL
    SELECT * FROM faltas_nodo2
    UNION ALL
    SELECT * FROM faltas_nodo3_local
)
SELECT
    uf.faculty_id,
    uf.first_name,
    uf.last_name,
    adm.email
FROM union_faltas uf
JOIN public.students_admin adm ON adm.id = uf.student_id
ORDER BY uf.faculty_id, uf.last_name, uf.first_name;
