"use server";

import { randomUUID } from "node:crypto";
import { refresh } from "next/cache";
import { getCatalogPool } from "@/lib/db/catalog";
import { invalidarPoolFacultad } from "@/lib/db/nodeResolver";
import { migrarNodoFacultad } from "@/lib/db/migrations";
import { q } from "@/lib/data";
import { ejecutar, texto, type EstadoAccion } from "./util";

// Acciones de servidor del módulo administrativo (arquitectura distribuida de 3 nodos).
// Todas siguen la firma (estadoPrevio, formData) para usarse con useActionState.

/* ───────────────────────── Facultades (catálogo central - Nodo 3) ───────────────────────── */

/** Registra una facultad en el catálogo y aplica el esquema + restricciones CHECK en su nodo. */
export async function crearFacultad(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const id = texto(fd, "id").toLowerCase();
    if (!/^[a-z0-9-]+$/.test(id)) throw new Error("El slug sólo admite minúsculas, números y guiones");
    const nodo = {
      db_host: texto(fd, "db_host"),
      db_port: Number(texto(fd, "db_port") || 5432),
      db_name: texto(fd, "db_name"),
      db_user: texto(fd, "db_user"),
      db_password: texto(fd, "db_password", false),
    };
    // 1. Migrar primero el nodo y aplicar restricciones CHECK (faculty_id = id)
    await migrarNodoFacultad(nodo, id);
    // 2. Registrar en el catálogo central
    await getCatalogPool().query(
      `INSERT INTO faculties (id, name, db_host, db_port, db_name, db_user, db_password)
       VALUES ($1, $2, $3, $4, $5, $6, $7)`,
      [id, texto(fd, "name"), nodo.db_host, nodo.db_port, nodo.db_name, nodo.db_user, nodo.db_password]
    );
    refresh();
    return "Facultad registrada y nodo migrado";
  });
}

/** Activa o desactiva una facultad. */
export async function alternarFacultad(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const id = texto(fd, "id");
    await getCatalogPool().query("UPDATE faculties SET is_active = NOT is_active WHERE id = $1", [id]);
    await invalidarPoolFacultad(id);
    refresh();
    return "Estado actualizado";
  });
}

/** Elimina una facultad del catálogo (los datos del nodo NO se borran). */
export async function eliminarFacultad(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const id = texto(fd, "id");
    await getCatalogPool().query("DELETE FROM faculties WHERE id = $1", [id]);
    await invalidarPoolFacultad(id);
    refresh();
    return "Facultad eliminada del catálogo";
  });
}

/* ───────────────────────── Entidades del nodo de facultad ───────────────────────── */

/** Crea una carrera (fragmentación horizontal primaria con faculty_id explícito). */
export async function crearCarrera(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    await q(facultad, "INSERT INTO degree_programs (faculty_id, code, name) VALUES ($1, $2, $3)", [
      facultad,
      texto(fd, "code").toUpperCase(),
      texto(fd, "name"),
    ]);
    refresh();
    return "Carrera creada";
  });
}

/** Crea un grupo vinculado a una carrera (fragmentación horizontal derivada). */
export async function crearGrupo(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    await q(
      facultad,
      "INSERT INTO groups (faculty_id, degree_program_id, code, academic_term) VALUES ($1, $2, $3, $4)",
      [facultad, texto(fd, "degree_program_id"), texto(fd, "code"), texto(fd, "academic_term")]
    );
    refresh();
    return "Grupo creado";
  });
}

/** Crea una materia en el catálogo de la facultad (fragmentación horizontal primaria). */
export async function crearMateria(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    await q(facultad, "INSERT INTO subjects (faculty_id, code, name, credits) VALUES ($1, $2, $3, $4)", [
      facultad,
      texto(fd, "code").toUpperCase(),
      texto(fd, "name"),
      Number(texto(fd, "credits", false) || 0),
    ]);
    refresh();
    return "Materia creada";
  });
}

/** Asigna una materia a un grupo, con profesor y horario opcionales. */
export async function asignarMateria(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    const dia = texto(fd, "day", false);
    const inicio = texto(fd, "start", false);
    const fin = texto(fd, "end", false);
    const horario = dia && inicio && fin ? JSON.stringify([{ day: dia, start: inicio, end: fin }]) : null;
    await q(
      facultad,
      `INSERT INTO group_subjects (faculty_id, group_id, subject_id, professor_id, schedule_json)
       VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (group_id, subject_id)
       DO UPDATE SET professor_id = EXCLUDED.professor_id,
                     schedule_json = COALESCE(EXCLUDED.schedule_json, group_subjects.schedule_json)`,
      [facultad, texto(fd, "group_id"), texto(fd, "subject_id"), texto(fd, "professor_id", false) || null, horario]
    );
    refresh();
    return "Asignación guardada";
  });
}

/**
 * Escritura distribuida para registrar un profesor (fragmentación híbrida):
 * 1. Inserta el fragmento académico en el nodo de la facultad (professors_academic).
 * 2. Inserta el fragmento vertical de contacto en el Nodo 3 (catalog_db.professors_contact).
 * 3. Si falla el paso 2, ejecuta compensación (rollback manual con DELETE en el nodo de facultad).
 */
export async function crearProfesor(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    const id = randomUUID();
    const numEmpleado = texto(fd, "employee_number");
    const nombre = texto(fd, "first_name");
    const apellidos = texto(fd, "last_name");
    const email = texto(fd, "email").toLowerCase();
    const telefono = texto(fd, "phone", false) || null;
    const oficina = texto(fd, "office_location", false) || null;

    // Paso 1: Fragmento académico en el nodo de la facultad
    await q(
      facultad,
      `INSERT INTO professors_academic (id, faculty_id, employee_number, first_name, last_name)
       VALUES ($1, $2, $3, $4, $5)`,
      [id, facultad, numEmpleado, nombre, apellidos]
    );

    // Paso 2: Fragmento de contacto en Nodo 3 (catalog_db) con compensación si falla
    try {
      await getCatalogPool().query(
        `INSERT INTO professors_contact (professor_id, faculty_id, email, phone, office_location)
         VALUES ($1, $2, $3, $4, $5)`,
        [id, facultad, email, telefono, oficina]
      );
    } catch (errorContacto) {
      // Compensación distribuida: revertir el registro académico para mantener consistencia
      await q(facultad, "DELETE FROM professors_academic WHERE id = $1", [id]).catch(() => {});
      throw errorContacto;
    }

    refresh();
    return "Profesor registrado (fragmentos académico y de contacto sincronizados)";
  });
}

/**
 * Escritura distribuida para registrar un alumno (fragmentación híbrida):
 * 1. Inserta el fragmento académico en el nodo de la facultad (students_academic).
 * 2. Inserta el fragmento vertical de contacto en el Nodo 3 (catalog_db.students_contact).
 * 3. Si falla el paso 2, ejecuta compensación (rollback manual con DELETE en el nodo de facultad).
 */
export async function crearAlumno(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    const id = randomUUID();
    const matricula = texto(fd, "enrollment_number");
    const nombre = texto(fd, "first_name");
    const apellidos = texto(fd, "last_name");
    const email = texto(fd, "email").toLowerCase();
    const telefono = texto(fd, "phone", false) || null;
    const direccion = texto(fd, "address", false) || null;
    const contactoEmergencia = texto(fd, "emergency_contact", false) || null;

    // Paso 1: Fragmento académico en el nodo de la facultad
    await q(
      facultad,
      `INSERT INTO students_academic (id, faculty_id, enrollment_number, first_name, last_name)
       VALUES ($1, $2, $3, $4, $5)`,
      [id, facultad, matricula, nombre, apellidos]
    );

    // Paso 2: Fragmento de contacto en Nodo 3 (catalog_db) con compensación si falla
    try {
      await getCatalogPool().query(
        `INSERT INTO students_contact (student_id, faculty_id, email, phone, address, emergency_contact)
         VALUES ($1, $2, $3, $4, $5, $6)`,
        [id, facultad, email, telefono, direccion, contactoEmergencia]
      );
    } catch (errorContacto) {
      // Compensación distribuida: revertir el registro académico para mantener consistencia
      await q(facultad, "DELETE FROM students_academic WHERE id = $1", [id]).catch(() => {});
      throw errorContacto;
    }

    refresh();
    return "Alumno registrado (fragmentos académico y de contacto sincronizados)";
  });
}

/**
 * Inscribe a uno o varios alumnos en una materia-grupo.
 * Si se marca "todo el grupo", se inscribe en todas las materias asignadas al grupo de la materia elegida.
 */
export async function inscribirAlumnos(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const facultad = texto(fd, "facultad");
    const alumnos = fd.getAll("student_id").map(String).filter(Boolean);
    if (alumnos.length === 0) throw new Error("Selecciona al menos un alumno");
    const materiaGrupo = texto(fd, "group_subject_id");
    const todoElGrupo = fd.get("todo_grupo") === "on";
    const filas = await q<{ count: number }>(
      facultad,
      `WITH destino AS (
         SELECT gs.id FROM group_subjects gs
          WHERE gs.id = $1
             OR ($3 AND gs.group_id = (SELECT group_id FROM group_subjects WHERE id = $1))
       ), ins AS (
         INSERT INTO student_enrollments (faculty_id, student_id, group_subject_id)
         SELECT $4, a, d.id FROM unnest($2::uuid[]) a CROSS JOIN destino d
         ON CONFLICT DO NOTHING RETURNING 1
       ) SELECT COUNT(*)::int AS count FROM ins`,
      [materiaGrupo, alumnos, todoElGrupo, facultad]
    );
    refresh();
    return `${filas[0]?.count ?? 0} inscripción(es) nueva(s)`;
  });
}

// Tablas que admiten borrado genérico por id desde el panel administrativo
const TABLAS_ELIMINABLES = {
  carrera: "degree_programs",
  grupo: "groups",
  materia: "subjects",
  asignacion: "group_subjects",
  profesor: "professors_academic",
  alumno: "students_academic",
  inscripcion: "student_enrollments",
} as const;

/**
 * Elimina un registro de una de las tablas permitidas del nodo de facultad.
 * En el caso de profesores y alumnos, elimina también su fragmento vertical en Nodo 3.
 */
export async function eliminarRegistro(_: EstadoAccion, fd: FormData): Promise<EstadoAccion> {
  return ejecutar(async () => {
    const tipo = texto(fd, "tipo") as keyof typeof TABLAS_ELIMINABLES;
    const tabla = TABLAS_ELIMINABLES[tipo];
    if (!tabla) throw new Error("Tipo de registro no válido");
    const facultad = texto(fd, "facultad");
    const id = texto(fd, "id");

    await q(facultad, `DELETE FROM ${tabla} WHERE id = $1`, [id]);

    // Limpiar también el fragmento vertical correspondiente en el Nodo 3 (catalog_db)
    if (tipo === "profesor") {
      await getCatalogPool().query("DELETE FROM professors_contact WHERE professor_id = $1", [id]);
    } else if (tipo === "alumno") {
      await getCatalogPool().query("DELETE FROM students_contact WHERE student_id = $1", [id]);
    }

    refresh();
    return "Registro eliminado";
  });
}
