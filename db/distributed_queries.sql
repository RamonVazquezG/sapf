-- ============================================================================
-- CONSULTAS DISTRIBUIDAS OPTIMIZADAS (FASE 4 - VERIFICACIÓN ACADÉMICA)
-- Demuestran reducción de tráfico de red mediante semijuntas y empuje de
-- selecciones (selection pushdown) a través de los 3 nodos físicos.
-- ============================================================================


-- ============================================================================
-- 1. CONSULTA NODO 1 (Ingeniería): Semijunta para alumnos con > 3 faltas
-- ============================================================================
-- Estrategia de optimización:
--   Paso A (Local en Nodo 1 - faculty_ingenieria_db):
--     Filtra attendance_records con status = 'AUSENTE', agrupa localmente por
--     student_id, aplica HAVING COUNT(*) > 3 y proyecta ÚNICAMENTE los UUIDs
--     (16 bytes por alumno) junto con matrícula y nombre.
--   Paso B (Remoto en Nodo 3 - catalog_db):
--     Recibe solo el conjunto reducido de UUIDs (semijunta) y devuelve
--     únicamente email, teléfono y contacto de emergencia de esos alumnos.

-- [Paso A - Ejecutar en Nodo 1: faculty_ingenieria_db]
SELECT
    sa.id AS student_id,
    sa.enrollment_number,
    sa.first_name,
    sa.last_name,
    COUNT(ar.id)::int AS total_faltas
FROM students_academic sa
JOIN attendance_records ar ON ar.student_id = sa.id
WHERE sa.faculty_id = 'ingenieria'
  AND ar.status = 'AUSENTE'
GROUP BY sa.id, sa.enrollment_number, sa.first_name, sa.last_name
HAVING COUNT(ar.id) > 3
ORDER BY total_faltas DESC;

-- [Paso B - Semijunta en Nodo 3: catalog_db usando los UUIDs proyectados del Paso A]
-- Reemplazar el arreglo con los UUIDs obtenidos en el Paso A (16 B por elemento).
SELECT
    sc.student_id,
    sc.email,
    sc.phone,
    sc.emergency_contact
FROM students_contact sc
WHERE sc.faculty_id = 'ingenieria'
  AND sc.student_id = ANY(ARRAY[
      -- Ejemplo: '00000000-0000-0000-0000-000000000000'::uuid
  ]::uuid[]);

-- [Alternativa integrada vía FDW desde Nodo 3: catalog_db]
-- El CTE faltosos se evalúa en Nodo 1 y proyecta solo los alumnos que superan 3 faltas
-- antes de cruzar localmente con students_contact.
WITH faltosos_ingenieria AS (
    SELECT
        sa.id AS student_id,
        sa.enrollment_number,
        sa.first_name,
        sa.last_name,
        COUNT(ar.id)::int AS total_faltas
    FROM fdw_ingenieria.students_academic sa
    JOIN fdw_ingenieria.attendance_records ar ON ar.student_id = sa.id
    WHERE sa.faculty_id = 'ingenieria'
      AND ar.status = 'AUSENTE'
    GROUP BY sa.id, sa.enrollment_number, sa.first_name, sa.last_name
    HAVING COUNT(ar.id) > 3
)
SELECT
    f.enrollment_number,
    f.first_name,
    f.last_name,
    f.total_faltas,
    sc.email,
    sc.phone,
    sc.emergency_contact
FROM faltosos_ingenieria f
JOIN students_contact sc ON sc.student_id = f.student_id
WHERE sc.faculty_id = 'ingenieria'
ORDER BY f.total_faltas DESC;


-- ============================================================================
-- 2. CONSULTA NODO 2 (Medicina): Semijunta para reporte diario de una materia
-- ============================================================================
-- Estrategia de optimización:
--   Paso A (Local en Nodo 2 - faculty_medicina_db):
--     Filtra attendance_sessions por session_date = CURRENT_DATE y el
--     group_subject_id específico, obteniendo solo los registros del día.
--   Paso B (Semijunta en Nodo 3 - catalog_db):
--     Cruza únicamente los student_id presentes en esa sesión con students_contact.

-- [Paso A - Ejecutar en Nodo 2: faculty_medicina_db]
-- Sustituir $group_subject_id por el UUID de la materia-grupo en Medicina.
SELECT
    sa.id AS student_id,
    sa.enrollment_number,
    sa.first_name,
    sa.last_name,
    ar.status,
    ar.remarks
FROM attendance_sessions s
JOIN attendance_records ar ON ar.session_id = s.id
JOIN students_academic sa ON sa.id = ar.student_id
WHERE s.faculty_id = 'medicina'
  AND s.session_date = CURRENT_DATE
  AND s.group_subject_id = '00000000-0000-0000-0000-000000000000'::uuid
ORDER BY sa.last_name, sa.first_name;

-- [Paso B - Semijunta en Nodo 3: catalog_db con los student_id del Paso A]
SELECT
    sc.student_id,
    sc.email,
    sc.phone
FROM students_contact sc
WHERE sc.faculty_id = 'medicina'
  AND sc.student_id = ANY(ARRAY[
      -- UUIDs proyectados del Paso A
  ]::uuid[]);

-- [Alternativa integrada vía FDW desde Nodo 3: catalog_db]
WITH sesion_hoy_medicina AS (
    SELECT
        sa.id AS student_id,
        sa.enrollment_number,
        sa.first_name,
        sa.last_name,
        ar.status,
        ar.remarks
    FROM fdw_medicina.attendance_sessions s
    JOIN fdw_medicina.attendance_records ar ON ar.session_id = s.id
    JOIN fdw_medicina.students_academic sa ON sa.id = ar.student_id
    WHERE s.faculty_id = 'medicina'
      AND s.session_date = CURRENT_DATE
      AND s.group_subject_id = '00000000-0000-0000-0000-000000000000'::uuid
)
SELECT
    m.enrollment_number,
    m.first_name,
    m.last_name,
    m.status,
    m.remarks,
    sc.email,
    sc.phone
FROM sesion_hoy_medicina m
JOIN students_contact sc ON sc.student_id = m.student_id
WHERE sc.faculty_id = 'medicina'
ORDER BY m.last_name, m.first_name;


-- ============================================================================
-- 3. CONSULTA NODO 3 (Sede Central): Empuje de selecciones (Selection Pushdown)
--    para reporte global de inasistencias de hoy en toda la universidad
-- ============================================================================
-- Estrategia de optimización:
--   Se empuja el filtro WHERE ar.status = 'AUSENTE' AND s.session_date = CURRENT_DATE
--   a cada rama remota (fdw_ingenieria, fdw_medicina, fdw_derecho) ANTES de ejecutar
--   el UNION ALL y el JOIN local con students_contact. Así, cada nodo transfiere
--   únicamente los alumnos ausentes del día de hoy y nunca la tabla completa.

WITH ausentes_hoy AS (
    -- Rama Nodo 1: Ingeniería (selección empujada al servidor remoto srv_ingenieria)
    SELECT sa.id AS student_id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name, s.session_date, ar.remarks
    FROM fdw_ingenieria.attendance_sessions s
    JOIN fdw_ingenieria.attendance_records ar ON ar.session_id = s.id
    JOIN fdw_ingenieria.students_academic sa ON sa.id = ar.student_id
    WHERE ar.status = 'AUSENTE'
      AND s.session_date = CURRENT_DATE

    UNION ALL

    -- Rama Nodo 2: Medicina (selección empujada al servidor remoto srv_medicina)
    SELECT sa.id AS student_id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name, s.session_date, ar.remarks
    FROM fdw_medicina.attendance_sessions s
    JOIN fdw_medicina.attendance_records ar ON ar.session_id = s.id
    JOIN fdw_medicina.students_academic sa ON sa.id = ar.student_id
    WHERE ar.status = 'AUSENTE'
      AND s.session_date = CURRENT_DATE

    UNION ALL

    -- Rama Nodo 3: Derecho (selección empujada al servidor remoto srv_derecho)
    SELECT sa.id AS student_id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name, s.session_date, ar.remarks
    FROM fdw_derecho.attendance_sessions s
    JOIN fdw_derecho.attendance_records ar ON ar.session_id = s.id
    JOIN fdw_derecho.students_academic sa ON sa.id = ar.student_id
    WHERE ar.status = 'AUSENTE'
      AND s.session_date = CURRENT_DATE
)
SELECT
    a.faculty_id,
    a.enrollment_number,
    a.last_name,
    a.first_name,
    sc.email,
    sc.phone,
    sc.emergency_contact,
    a.session_date,
    a.remarks
FROM ausentes_hoy a
JOIN students_contact sc ON sc.student_id = a.student_id
ORDER BY a.faculty_id, a.last_name, a.first_name;
