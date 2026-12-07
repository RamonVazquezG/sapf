-- Query 1.
-- ============================================================================
-- Objetivo: Obtener first_name, last_name, email y phone de los alumnos de
-- Ingeniería que registraron falta (status = 'AUSENTE') en la materia con código 'BDD-161'.
-- ============================================================================

SELECT DISTINCT s.first_name, s.last_name, s.email, s.phone
FROM students s
JOIN attendance_records ar ON ar.student_id = s.id
JOIN attendance_sessions ases ON ases.id = ar.session_id
JOIN group_subjects gs ON gs.id = ases.group_subject_id
JOIN subjects sub ON sub.id = gs.subject_id
WHERE s.faculty_id = 'ingenieria'
  AND sub.code = 'BDD-161'
  AND ar.status = 'AUSENTE';

-- Query 2
-- ============================================================================
-- Objetivo: Obtener enrollment_number, first_name, last_name, email,
-- session_date y status de todos los alumnos de Medicina en la sesión del
-- '2026-12-06' de la materia 'MED-205'.
-- ============================================================================
SELECT s.enrollment_number, s.first_name, s.last_name, s.email, ases.session_date, ar.status
FROM students s
JOIN attendance_records ar ON ar.student_id = s.id
JOIN attendance_sessions ases ON ases.id = ar.session_id
JOIN group_subjects gs ON gs.id = ases.group_subject_id
JOIN subjects sub ON sub.id = gs.subject_id
WHERE s.faculty_id = 'medicina'
  AND sub.code = 'MED-205'
  AND ases.session_date = '2026-12-03';

-- Query 3
-- ============================================================================
-- Objetivo: Reporte global de todas las inasistencias (status = 'AUSENTE')
-- del día '2026-12-06' en las 3 facultades, mostrando faculty_id, first_name,
-- last_name y email.
-- ============================================================================
SELECT s.faculty_id, s.first_name, s.last_name, s.email
FROM students s
JOIN attendance_records ar ON ar.student_id = s.id
JOIN attendance_sessions ases ON ases.id = ar.session_id
WHERE ases.session_date = '2026-12-06'
  AND ar.status = 'AUSENTE';
