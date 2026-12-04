-- ============================================================================
-- NODO 3: CATÁLOGO GLOBAL Y FRAGMENTOS VERTICALES ADMINISTRATIVOS (catalog_db)
-- ============================================================================

-- 1. Catálogo de Nodos/Facultades
CREATE TABLE IF NOT EXISTS faculties (
    id VARCHAR(64) PRIMARY KEY,       -- 'ingenieria', 'medicina', 'derecho'
    name VARCHAR(255) NOT NULL,
    db_host VARCHAR(255) NOT NULL,    -- IP de Tailscale (ej. 100.64.0.1)
    db_port INT DEFAULT 5432,
    db_name VARCHAR(128) NOT NULL,
    db_user VARCHAR(128) NOT NULL,
    db_password VARCHAR(255) NOT NULL,
    is_active BOOLEAN DEFAULT true,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
);

-- Semilla inicial para 3 Nodos Físicos vía Tailscale (ajustar IPs reales en .env/despliegue)
INSERT INTO faculties (id, name, db_host, db_port, db_name, db_user, db_password) VALUES
    ('ingenieria', 'Facultad de Ingeniería', '100.64.0.1', 5432, 'faculty_ingenieria_db', 'postgres', 'postgres_password'),
    ('medicina',   'Facultad de Medicina',   '100.64.0.2', 5432, 'faculty_medicina_db',   'postgres', 'postgres_password'),
    ('derecho',    'Facultad de Derecho',    '100.64.0.3', 5432, 'faculty_derecho_db',    'postgres', 'postgres_password')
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
