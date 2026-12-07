import "server-only";
import { connection } from "next/server";
import { getCatalogPool } from "./db/catalog";
import { getFacultyDbPool } from "./db/nodeResolver";

// Capa de acceso a datos distribuida (nodos de facultad + fragmentos verticales en catalog_db).
// Todas las consultas reciben el slug de la facultad para enrutar al nodo correspondiente.

export type EstadoAsistencia = "PRESENTE" | "AUSENTE" | "RETARDO" | "JUSTIFICADO";
export const ESTADOS: EstadoAsistencia[] = ["PRESENTE", "AUSENTE", "RETARDO", "JUSTIFICADO"];

export type Carrera = { id: string; code: string; name: string; total_grupos: number };
export type Grupo = { id: string; degree_program_id: string; code: string; academic_term: string; programa: string };
export type Materia = { id: string; code: string; name: string; credits: number };

/** Fragmento vertical académico de un profesor (reside en el nodo de su facultad). */
export type ProfesorAcademico = {
  id: string;
  employee_number: string;
  first_name: string;
  last_name: string;
};

/** Perfil reconstruido de un profesor (fragmento académico + fragmento vertical de contacto en Nodo 3). */
export type Profesor = ProfesorAcademico & {
  email: string;
  phone: string | null;
  office_location: string | null;
};

/** Fragmento vertical académico de un alumno (reside en el nodo de su facultad). */
export type AlumnoAcademico = {
  id: string;
  enrollment_number: string;
  first_name: string;
  last_name: string;
};

/** Perfil reconstruido de un alumno (fragmento académico + fragmento vertical de contacto en Nodo 3). */
export type Alumno = AlumnoAcademico & {
  email: string;
  phone: string | null;
  address: string | null;
  emergency_contact: string | null;
};

export type MateriaGrupo = {
  id: string;
  group_id: string;
  subject_id: string;
  professor_id: string | null;
  subject_code: string;
  subject_name: string;
  group_code: string;
  academic_term: string;
  programa: string;
  degree_program_id: string;
  profesor: string | null;
  schedule_json: { day: string; start: string; end: string }[] | null;
  total_alumnos: number;
};

/**
 * Ejecuta una consulta parametrizada contra el nodo de la facultad indicada.
 */
export async function q<T>(facultad: string, sql: string, params: unknown[] = []): Promise<T[]> {
  // Las consultas a los nodos siempre se resuelven en tiempo de petición
  await connection();
  const pool = await getFacultyDbPool(facultad);
  const { rows } = await pool.query(sql, params);
  return rows as T[];
}

/** Lista las carreras con su número de grupos. */
export function listarCarreras(f: string) {
  return q<Carrera>(
    f,
    `SELECT p.id, p.code, p.name, COUNT(g.id)::int AS total_grupos
       FROM degree_programs p LEFT JOIN groups g ON g.degree_program_id = p.id
      GROUP BY p.id ORDER BY p.name`
  );
}

/** Obtiene una carrera por id. */
export async function obtenerCarrera(f: string, id: string) {
  const r = await q<Carrera>(f, "SELECT id, code, name, 0 AS total_grupos FROM degree_programs WHERE id = $1", [id]);
  return r[0] ?? null;
}

/** Lista grupos, opcionalmente filtrados por carrera. */
export function listarGrupos(f: string, carreraId?: string) {
  return q<Grupo>(
    f,
    `SELECT g.id, g.degree_program_id, g.code, g.academic_term, p.name AS programa
       FROM groups g JOIN degree_programs p ON p.id = g.degree_program_id
      WHERE ($1::uuid IS NULL OR g.degree_program_id = $1)
      ORDER BY p.name, g.academic_term DESC, g.code`,
    [carreraId ?? null]
  );
}

/** Obtiene un grupo por id. */
export async function obtenerGrupo(f: string, id: string) {
  const r = await q<Grupo>(
    f,
    `SELECT g.id, g.degree_program_id, g.code, g.academic_term, p.name AS programa
       FROM groups g JOIN degree_programs p ON p.id = g.degree_program_id WHERE g.id = $1`,
    [id]
  );
  return r[0] ?? null;
}

/** Lista el catálogo de materias. */
export function listarMaterias(f: string) {
  return q<Materia>(f, "SELECT id, code, name, credits FROM subjects ORDER BY code");
}

/**
 * Lista profesores reconstruyendo su fragmento híbrido mediante estrategia de semijunta:
 * 1. Obtiene el fragmento académico desde el nodo de la facultad.
 * 2. Envía únicamente el arreglo de UUIDs (16 B c/u) al Nodo 3 (catalog_db) para recuperar
 *    los datos de contacto (email, phone, office_location).
 */
export async function listarProfesores(f: string): Promise<Profesor[]> {
  const academicos = await q<ProfesorAcademico>(
    f,
    "SELECT id, employee_number, first_name, last_name FROM professors_academic ORDER BY last_name, first_name"
  );
  if (academicos.length === 0) return [];

  // Semijunta hacia Nodo 3 (catalog_db): proyectamos solo los UUIDs necesarios
  const ids = academicos.map((p) => p.id);
  const { rows: contactos } = await getCatalogPool().query<{
    professor_id: string;
    email: string;
    phone: string | null;
    office_location: string | null;
  }>(
    `SELECT professor_id, email, phone, office_location
       FROM professors_contact
      WHERE professor_id = ANY($1::uuid[])`,
    [ids]
  );

  const mapaContacto = new Map(contactos.map((c) => [c.professor_id, c]));
  return academicos.map((p) => {
    const c = mapaContacto.get(p.id);
    return {
      ...p,
      email: c?.email ?? "—",
      phone: c?.phone ?? null,
      office_location: c?.office_location ?? null,
    };
  });
}

/**
 * Lista alumnos reconstruyendo su fragmento híbrido mediante estrategia de semijunta:
 * 1. Obtiene el fragmento académico desde el nodo de la facultad.
 * 2. Envía únicamente el arreglo de UUIDs (16 B c/u) al Nodo 3 (catalog_db) para recuperar
 *    los datos de contacto (email, phone, address, emergency_contact).
 */
export async function listarAlumnos(f: string): Promise<Alumno[]> {
  const academicos = await q<AlumnoAcademico>(
    f,
    "SELECT id, enrollment_number, first_name, last_name FROM students_academic ORDER BY last_name, first_name"
  );
  if (academicos.length === 0) return [];

  // Semijunta hacia Nodo 3 (catalog_db): proyectamos solo los UUIDs necesarios
  const ids = academicos.map((a) => a.id);
  const { rows: contactos } = await getCatalogPool().query<{
    student_id: string;
    email: string;
    phone: string | null;
    address: string | null;
    emergency_contact: string | null;
  }>(
    `SELECT student_id, email, phone, address, emergency_contact
       FROM students_contact
      WHERE student_id = ANY($1::uuid[])`,
    [ids]
  );

  const mapaContacto = new Map(contactos.map((c) => [c.student_id, c]));
  return academicos.map((a) => {
    const c = mapaContacto.get(a.id);
    return {
      ...a,
      email: c?.email ?? "—",
      phone: c?.phone ?? null,
      address: c?.address ?? null,
      emergency_contact: c?.emergency_contact ?? null,
    };
  });
}

const SELECT_MATERIA_GRUPO = `
  SELECT gs.id, gs.group_id, gs.subject_id, gs.professor_id, gs.schedule_json,
         s.code AS subject_code, s.name AS subject_name,
         g.code AS group_code, g.academic_term, g.degree_program_id, p.name AS programa,
         CASE WHEN pr.id IS NULL THEN NULL ELSE pr.first_name || ' ' || pr.last_name END AS profesor,
         (SELECT COUNT(*)::int FROM student_enrollments se WHERE se.group_subject_id = gs.id) AS total_alumnos
    FROM group_subjects gs
    JOIN subjects s ON s.id = gs.subject_id
    JOIN groups g ON g.id = gs.group_id
    JOIN degree_programs p ON p.id = g.degree_program_id
    LEFT JOIN professors_academic pr ON pr.id = gs.professor_id`;

/** Lista asignaciones materia-grupo, opcionalmente de un grupo concreto. */
export function listarMateriasGrupo(f: string, grupoId?: string) {
  return q<MateriaGrupo>(
    f,
    `${SELECT_MATERIA_GRUPO} WHERE ($1::uuid IS NULL OR gs.group_id = $1) ORDER BY p.name, g.code, s.code`,
    [grupoId ?? null]
  );
}

/** Obtiene una asignación materia-grupo por id. */
export async function obtenerMateriaGrupo(f: string, id: string) {
  const r = await q<MateriaGrupo>(f, `${SELECT_MATERIA_GRUPO} WHERE gs.id = $1`, [id]);
  return r[0] ?? null;
}

/**
 * Lista los alumnos inscritos en una materia-grupo (consulta 100% local en el nodo de facultad
 * para que el pase de lista diario no dependa del Nodo 3).
 */
export function listarInscritos(f: string, materiaGrupoId: string) {
  return q<AlumnoAcademico>(
    f,
    `SELECT st.id, st.enrollment_number, st.first_name, st.last_name
       FROM student_enrollments se JOIN students_academic st ON st.id = se.student_id
      WHERE se.group_subject_id = $1 ORDER BY st.last_name, st.first_name`,
    [materiaGrupoId]
  );
}

export type Sesion = {
  id: string;
  session_date: string;
  signed_off_at: Date | null;
  firmante: string | null;
  presentes: number;
  ausentes: number;
  retardos: number;
  justificados: number;
};

/** Lista las sesiones de una materia-grupo con el resumen de estados (consulta 100% local). */
export function listarSesiones(f: string, materiaGrupoId: string) {
  return q<Sesion>(
    f,
    `SELECT s.id, to_char(s.session_date, 'YYYY-MM-DD') AS session_date, s.signed_off_at,
            CASE WHEN pr.id IS NULL THEN NULL ELSE pr.first_name || ' ' || pr.last_name END AS firmante,
            COUNT(*) FILTER (WHERE r.status = 'PRESENTE')::int AS presentes,
            COUNT(*) FILTER (WHERE r.status = 'AUSENTE')::int AS ausentes,
            COUNT(*) FILTER (WHERE r.status = 'RETARDO')::int AS retardos,
            COUNT(*) FILTER (WHERE r.status = 'JUSTIFICADO')::int AS justificados
       FROM attendance_sessions s
       LEFT JOIN attendance_records r ON r.session_id = s.id
       LEFT JOIN professors_academic pr ON pr.id = s.signed_off_by
      WHERE s.group_subject_id = $1
      GROUP BY s.id, pr.id ORDER BY s.session_date DESC`,
    [materiaGrupoId]
  );
}

export type ResumenAlumno = AlumnoAcademico & {
  presentes: number;
  ausentes: number;
  retardos: number;
  justificados: number;
  total: number;
  porcentaje: number | null;
};

/**
 * Calcula el porcentaje de asistencia por alumno en una materia-grupo (consulta 100% local).
 * Regla: PRESENTE y JUSTIFICADO cuentan como asistencia completa, RETARDO cuenta como asistencia.
 */
export function resumenPorAlumno(f: string, materiaGrupoId: string) {
  return q<ResumenAlumno>(
    f,
    `SELECT st.id, st.enrollment_number, st.first_name, st.last_name,
            COUNT(r.id) FILTER (WHERE r.status = 'PRESENTE')::int AS presentes,
            COUNT(r.id) FILTER (WHERE r.status = 'AUSENTE')::int AS ausentes,
            COUNT(r.id) FILTER (WHERE r.status = 'RETARDO')::int AS retardos,
            COUNT(r.id) FILTER (WHERE r.status = 'JUSTIFICADO')::int AS justificados,
            COUNT(r.id)::int AS total,
            CASE WHEN COUNT(r.id) = 0 THEN NULL
                 ELSE ROUND(100.0 * COUNT(r.id) FILTER (WHERE r.status <> 'AUSENTE') / COUNT(r.id), 1)::float END AS porcentaje
       FROM student_enrollments se
       JOIN students_academic st ON st.id = se.student_id
       LEFT JOIN attendance_sessions s ON s.group_subject_id = se.group_subject_id
       LEFT JOIN attendance_records r ON r.session_id = s.id AND r.student_id = st.id
      WHERE se.group_subject_id = $1
      GROUP BY st.id ORDER BY st.last_name, st.first_name`,
    [materiaGrupoId]
  );
}

/** Obtiene una sesión (por fecha) y los estados registrados de cada alumno. */
export async function obtenerSesionPorFecha(f: string, materiaGrupoId: string, fecha: string) {
  const sesiones = await q<{ id: string; signed_off_at: Date | null }>(
    f,
    "SELECT id, signed_off_at FROM attendance_sessions WHERE group_subject_id = $1 AND session_date = $2",
    [materiaGrupoId, fecha]
  );
  const sesion = sesiones[0] ?? null;
  const registros = sesion
    ? await q<{ student_id: string; status: EstadoAsistencia; remarks: string | null }>(
        f,
        "SELECT student_id, status, remarks FROM attendance_records WHERE session_id = $1",
        [sesion.id]
      )
    : [];
  return { sesion, registros };
}
