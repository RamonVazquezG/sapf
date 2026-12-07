import "server-only";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { crearPoolParaFacultad, getFacultyDbPool } from "./nodeResolver";
import { listarFacultades, type Facultad } from "./catalog";

// Tablas del nodo de facultad que requieren restricción CHECK (faculty_id = '<slug>')
// para garantizar la regla formal de disjunción en la fragmentación horizontal.
const TABLAS_FRAGMENTADAS = [
  "degree_programs",
  "professors_academic",
  "groups",
  "subjects",
  "group_subjects",
  "students_academic",
  "student_enrollments",
  "attendance_sessions",
  "attendance_records",
] as const;

/**
 * Lee el esquema SQL idempotente que se replica en cada nodo de facultad.
 */
async function leerEsquemaFacultad(): Promise<string> {
  return readFile(path.join(process.cwd(), "db", "faculty.sql"), "utf8");
}

/**
 * Construye el SQL idempotente para aplicar la restricción CHECK (faculty_id = '<slug>')
 * en todas las tablas fragmentadas de un nodo de facultad.
 */
export function sqlRestriccionesDisjuncion(facultySlug: string): string {
  if (!/^[a-z0-9-]+$/.test(facultySlug)) {
    throw new Error(`Slug de facultad inválido para restricción CHECK: "${facultySlug}"`);
  }
  return TABLAS_FRAGMENTADAS.map(
    (tabla) => `
DO $$ BEGIN
  ALTER TABLE ${tabla}
    ADD CONSTRAINT chk_${tabla}_faculty_id CHECK (faculty_id = '${facultySlug}');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;`
  ).join("\n");
}

/**
 * Aplica (o re-aplica) el esquema de facultad y las restricciones de disjunción
 * horizontal sobre un nodo concreto.
 * Se usa al registrar una nueva facultad desde el panel administrativo.
 */
export async function migrarNodoFacultad(
  conexion: Pick<Facultad, "db_host" | "db_port" | "db_name" | "db_user" | "db_password">,
  facultySlug?: string
): Promise<void> {
  const pool = crearPoolParaFacultad(conexion);
  try {
    await pool.query(await leerEsquemaFacultad());
    if (facultySlug) {
      await pool.query(sqlRestriccionesDisjuncion(facultySlug));
    }
  } finally {
    await pool.end();
  }
}

export type EstadoNodo = {
  id: string;
  name: string;
  destino: string;
  ok: boolean;
  latenciaMs: number | null;
  error?: string;
};

/**
 * Verifica la salud de cada nodo de facultad ejecutando un SELECT 1 con tiempo límite.
 */
export async function verificarSaludNodos(): Promise<EstadoNodo[]> {
  const facultades = await listarFacultades();
  return Promise.all(
    facultades.map(async (f): Promise<EstadoNodo> => {
      const destino = `${f.db_host}:${f.db_port}/${f.db_name}`;
      if (!f.is_active) return { id: f.id, name: f.name, destino, ok: false, latenciaMs: null, error: "Inactiva" };
      const inicio = Date.now();
      try {
        const pool = await getFacultyDbPool(f.id);
        await pool.query("SELECT 1");
        return { id: f.id, name: f.name, destino, ok: true, latenciaMs: Date.now() - inicio };
      } catch (e) {
        return { id: f.id, name: f.name, destino, ok: false, latenciaMs: null, error: (e as Error).message };
      }
    })
  );
}
