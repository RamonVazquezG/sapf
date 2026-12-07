-- ============================================================================
-- NODO 3: CATÁLOGO GLOBAL Y FRAGMENTOS VERTICALES ADMINISTRATIVOS (catalog_db)
-- Rama de simulación Docker (puertos locales 5433, 5434, 5435 para Next.js)
-- ============================================================================

-- 1. Catálogo de Nodos/Facultades
CREATE TABLE IF NOT EXISTS faculties (
    id VARCHAR(64) PRIMARY KEY,       -- 'ingenieria', 'medicina', 'derecho'
    name VARCHAR(255) NOT NULL,
    db_host VARCHAR(255) NOT NULL,    -- Host accesible desde Next.js (localhost en simulación Docker)
    db_port INT DEFAULT 5432,
    db_name VARCHAR(128) NOT NULL,
    db_user VARCHAR(128) NOT NULL,
    db_password VARCHAR(255) NOT NULL,
    is_active BOOLEAN DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Semilla para simulación Docker (3 nodos en localhost con puertos diferenciados)
INSERT INTO faculties (id, name, db_host, db_port, db_name, db_user, db_password) VALUES
    ('ingenieria', 'Facultad de Ingeniería', 'localhost', 5433, 'faculty_ingenieria_db', 'postgres', 'postgres_password'),
    ('medicina',   'Facultad de Medicina',   'localhost', 5434, 'faculty_medicina_db',   'postgres', 'postgres_password'),
    ('derecho',    'Facultad de Derecho',    'localhost', 5436, 'catalog_db',            'postgres', 'root_password')
ON CONFLICT (id) DO NOTHING;

-- 2. FRAGMENTO VERTICAL GLOBAL: Datos de Contacto/Admin de Profesores
-- Reconstrucción: professors_academic_i JOIN professors_contact ON id = professor_id
CREATE TABLE IF NOT EXISTS professors_contact (
    professor_id UUID PRIMARY KEY,
    faculty_id VARCHAR(64) NOT NULL REFERENCES faculties(id) ON DELETE RESTRICT,
    email VARCHAR(255) UNIQUE NOT NULL,
    phone VARCHAR(32),
    office_location VARCHAR(128),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- 3. FRAGMENTO VERTICAL GLOBAL: Datos de Contacto/Admin de Alumnos
-- Reconstrucción: students_academic_i JOIN students_contact ON id = student_id
CREATE TABLE IF NOT EXISTS students_contact (
    student_id UUID PRIMARY KEY,
    faculty_id VARCHAR(64) NOT NULL REFERENCES faculties(id) ON DELETE RESTRICT,
    email VARCHAR(255) UNIQUE NOT NULL,
    phone VARCHAR(32),
    address TEXT,
    emergency_contact VARCHAR(255),
    updated_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_students_contact_faculty ON students_contact(faculty_id);
CREATE INDEX IF NOT EXISTS idx_professors_contact_faculty ON professors_contact(faculty_id);

-- Vista de compatibilidad para los queries distribuidos (AlternativasConsulta1/2/3.sql)
-- Expone student_id como id para coincidir con fdw_central.students_admin y public.students_admin
CREATE OR REPLACE VIEW students_admin AS
SELECT
    student_id AS id,
    faculty_id,
    email,
    phone,
    address,
    emergency_contact,
    updated_at
FROM students_contact;
