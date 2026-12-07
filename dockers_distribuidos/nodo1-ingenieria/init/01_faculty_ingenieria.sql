-- ============================================================================
-- NODO 1 (PC 1): ESQUEMA DE FACULTAD DE INGENIERÍA (faculty_ingenieria_db)
-- Incluye fragmentación horizontal con CHECK (faculty_id = 'ingenieria')
-- y vista students_acad para compatibilidad con AlternativasConsulta1.sql.
-- ============================================================================

-- 1. Carreras (Fragmentación Horizontal Primaria)
CREATE TABLE IF NOT EXISTS degree_programs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    code VARCHAR(32) UNIQUE NOT NULL,
    name VARCHAR(255) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- 2. Profesores - Fragmento Híbrido (Vertical Académico + Horizontal)
CREATE TABLE IF NOT EXISTS professors_academic (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    employee_number VARCHAR(64) UNIQUE NOT NULL,
    first_name VARCHAR(128) NOT NULL,
    last_name VARCHAR(128) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- 3. Grupos (Fragmentación Horizontal Derivada)
CREATE TABLE IF NOT EXISTS groups (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    degree_program_id UUID NOT NULL REFERENCES degree_programs(id) ON DELETE CASCADE,
    code VARCHAR(64) NOT NULL,
    academic_term VARCHAR(32) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- 4. Materias (Fragmentación Horizontal Primaria)
CREATE TABLE IF NOT EXISTS subjects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    code VARCHAR(32) NOT NULL,
    name VARCHAR(255) NOT NULL,
    credits INT DEFAULT 0,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- 5. Materias asignadas a grupos y profesores (Horizontal Derivada)
CREATE TABLE IF NOT EXISTS group_subjects (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    group_id UUID NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
    subject_id UUID NOT NULL REFERENCES subjects(id) ON DELETE CASCADE,
    professor_id UUID REFERENCES professors_academic(id) ON DELETE SET NULL,
    schedule_json JSONB,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    UNIQUE(group_id, subject_id)
);

-- 6. Alumnos - Fragmento Híbrido (Vertical Académico + Horizontal)
CREATE TABLE IF NOT EXISTS students_academic (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    enrollment_number VARCHAR(64) UNIQUE NOT NULL,
    first_name VARCHAR(128) NOT NULL,
    last_name VARCHAR(128) NOT NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Vista de compatibilidad para AlternativasConsulta1.sql y fdw_nodo1
CREATE OR REPLACE VIEW students_acad AS
SELECT id, faculty_id, enrollment_number, first_name, last_name, created_at
FROM students_academic;

-- 7. Inscripciones de alumnos (Horizontal Derivada)
CREATE TABLE IF NOT EXISTS student_enrollments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    student_id UUID NOT NULL REFERENCES students_academic(id) ON DELETE CASCADE,
    group_subject_id UUID NOT NULL REFERENCES group_subjects(id) ON DELETE CASCADE,
    enrolled_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    UNIQUE(student_id, group_subject_id)
);

-- 8. Sesiones de asistencia (Horizontal Derivada)
CREATE TABLE IF NOT EXISTS attendance_sessions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    group_subject_id UUID NOT NULL REFERENCES group_subjects(id) ON DELETE CASCADE,
    session_date DATE NOT NULL DEFAULT CURRENT_DATE,
    signed_off_at TIMESTAMP WITH TIME ZONE,
    signed_off_by UUID REFERENCES professors_academic(id) ON DELETE SET NULL,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    UNIQUE(group_subject_id, session_date)
);

-- Tipo enumerado de estados de asistencia
DO $$ BEGIN
    CREATE TYPE attendance_status AS ENUM ('PRESENTE', 'AUSENTE', 'RETARDO', 'JUSTIFICADO');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;

-- 9. Registros de asistencia (Horizontal Derivada)
CREATE TABLE IF NOT EXISTS attendance_records (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    faculty_id VARCHAR(64) NOT NULL CHECK (faculty_id = 'ingenieria'),
    session_id UUID NOT NULL REFERENCES attendance_sessions(id) ON DELETE CASCADE,
    student_id UUID NOT NULL REFERENCES students_academic(id) ON DELETE CASCADE,
    status attendance_status NOT NULL DEFAULT 'AUSENTE',
    remarks TEXT,
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
    UNIQUE(session_id, student_id)
);
