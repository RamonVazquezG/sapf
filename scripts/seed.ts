/**
 * Carga datos de demostración en los 3 nodos de facultad activos (ingenieria, medicina, derecho)
 * y sincroniza los fragmentos verticales de contacto en el Nodo 3 (catalog_db).
 * Incluye materias y sesiones de asistencia compatibles con db/Querys Distribuidos/
 * (BD-301, BDD-161, MED-205, fechas 2026-12-03 y 2026-12-06).
 * Es idempotente gracias a ON CONFLICT. Uso: pnpm run seed (o pnpm db:seed)
 */
import { randomUUID } from "node:crypto";
import { Pool } from "pg";

type DemoFacultad = {
  carrera: [string, string];
  materias: [string, string, number][];
  profesor: {
    employee_number: string;
    first_name: string;
    last_name: string;
    email: string;
    phone: string;
    office_location: string;
  };
};

// Datos de ejemplo por facultad (3 nodos) alineados con db/Querys Distribuidos/
const DEMO: Record<string, DemoFacultad> = {
  ingenieria: {
    carrera: ["ISC", "Ingeniería en Sistemas Computacionales"],
    materias: [
      ["BD-301", "Bases de Datos Distribuidas", 8],
      ["BDD-161", "Taller de Bases de Datos Distribuidas", 6],
      ["CS101", "Programación I", 8],
      ["MA101", "Cálculo Diferencial", 6],
    ],
    profesor: {
      employee_number: "E-1001",
      first_name: "Ana",
      last_name: "Torres",
      email: "ana.torres@uni.mx",
      phone: "555-100-1001",
      office_location: "Edificio A, Cubículo 12",
    },
  },
  medicina: {
    carrera: ["MED", "Médico Cirujano"],
    materias: [
      ["MED-205", "Fisiología Médica", 10],
      ["AN101", "Anatomía I", 10],
      ["BQ101", "Bioquímica", 8],
    ],
    profesor: {
      employee_number: "E-2001",
      first_name: "Luis",
      last_name: "Ramírez",
      email: "luis.ramirez@uni.mx",
      phone: "555-200-2001",
      office_location: "Edificio B, Laboratorio 4",
    },
  },
  derecho: {
    carrera: ["DER", "Licenciatura en Derecho"],
    materias: [
      ["DE101", "Derecho Constitucional", 8],
      ["DE102", "Derecho Civil I", 8],
    ],
    profesor: {
      employee_number: "E-3001",
      first_name: "Carlos",
      last_name: "Mendoza",
      email: "carlos.mendoza@uni.mx",
      phone: "555-300-3001",
      office_location: "Edificio C, Despacho 7",
    },
  },
};

const NOMBRES = ["Sofía", "Mateo", "Valentina", "Santiago", "Camila", "Diego", "Regina", "Emiliano"];
const APELLIDOS = ["García", "Hernández", "López", "Martínez", "Pérez", "Sánchez", "Romero", "Flores"];
// Fechas de prueba usadas en db/Querys Distribuidos/
const FECHAS_DEMO = ["2026-12-03", "2026-12-06"];
const ESTADOS_PATRON = ["AUSENTE", "PRESENTE", "AUSENTE", "RETARDO", "PRESENTE", "JUSTIFICADO", "AUSENTE", "PRESENTE"] as const;

async function main() {
  const catalogo = new Pool({
    connectionString:
      process.env.CATALOG_DATABASE_URL ?? "postgres://postgres:root_password@100.64.0.3:5432/catalog_db",
  });
  const { rows: nodos } = await catalogo.query("SELECT * FROM faculties WHERE is_active = true ORDER BY id");

  try {
    for (const n of nodos) {
      const demo = DEMO[n.id];
      if (!demo) continue;
      const db = new Pool({
        host: n.db_host,
        port: n.db_port,
        database: n.db_name,
        user: n.db_user,
        password: n.db_password,
        connectionTimeoutMillis: 5000,
      });

      try {
        // 1. Carrera y grupo con faculty_id explícito
        const carrera = (
          await db.query(
            `INSERT INTO degree_programs (faculty_id, code, name) VALUES ($1, $2, $3)
             ON CONFLICT (code) DO UPDATE SET name = EXCLUDED.name RETURNING id`,
            [n.id, demo.carrera[0], demo.carrera[1]]
          )
        ).rows[0].id;

        let grupo = (
          await db.query("SELECT id FROM groups WHERE degree_program_id = $1 AND code = '101'", [carrera])
        ).rows[0]?.id;
        grupo ??= (
          await db.query(
            `INSERT INTO groups (faculty_id, degree_program_id, code, academic_term)
             VALUES ($1, $2, '101', '2026-2') RETURNING id`,
            [n.id, carrera]
          )
        ).rows[0].id;

        // 2. Profesor (escritura distribuida: fragmento académico en facultad + contacto en Nodo 3)
        const nuevoProfId = randomUUID();
        const profesor = (
          await db.query(
            `INSERT INTO professors_academic (id, faculty_id, employee_number, first_name, last_name)
             VALUES ($1, $2, $3, $4, $5)
             ON CONFLICT (employee_number) DO UPDATE SET first_name = EXCLUDED.first_name
             RETURNING id`,
            [nuevoProfId, n.id, demo.profesor.employee_number, demo.profesor.first_name, demo.profesor.last_name]
          )
        ).rows[0].id;

        await catalogo.query(
          `INSERT INTO professors_contact (professor_id, faculty_id, email, phone, office_location)
           VALUES ($1, $2, $3, $4, $5)
           ON CONFLICT (professor_id) DO UPDATE
             SET email = EXCLUDED.email, phone = EXCLUDED.phone,
                 office_location = EXCLUDED.office_location, updated_at = NOW()`,
          [profesor, n.id, demo.profesor.email, demo.profesor.phone, demo.profesor.office_location]
        );

        // 3. Alumnos (escritura distribuida: fragmento académico en facultad + contacto en Nodo 3)
        const alumnos: string[] = [];
        for (let i = 0; i < NOMBRES.length; i++) {
          const mat = `${n.id.slice(0, 3).toUpperCase()}26${String(i + 1).padStart(3, "0")}`;
          const nuevoAlumnoId = randomUUID();
          const alumnoId: string = (
            await db.query(
              `INSERT INTO students_academic (id, faculty_id, enrollment_number, first_name, last_name)
               VALUES ($1, $2, $3, $4, $5)
               ON CONFLICT (enrollment_number) DO UPDATE SET first_name = EXCLUDED.first_name
               RETURNING id`,
              [nuevoAlumnoId, n.id, mat, NOMBRES[i], APELLIDOS[i]]
            )
          ).rows[0].id;

          await catalogo.query(
            `INSERT INTO students_contact (student_id, faculty_id, email, phone, address, emergency_contact)
             VALUES ($1, $2, $3, $4, $5, $6)
             ON CONFLICT (student_id) DO UPDATE
               SET email = EXCLUDED.email, phone = EXCLUDED.phone, updated_at = NOW()`,
            [
              alumnoId,
              n.id,
              `${mat.toLowerCase()}@alumnos.uni.mx`,
              `555-${String(i + 1).padStart(3, "0")}-${mat.slice(-3)}`,
              `Av. Universidad #${100 + i}, Campus ${n.id}`,
              `Tutor de ${NOMBRES[i]} (${APELLIDOS[i]})`,
            ]
          );
          alumnos.push(alumnoId);
        }

        // 4. Materias asignadas al grupo, inscripción de alumnos y sesiones de asistencia de prueba
        for (let mIdx = 0; mIdx < demo.materias.length; mIdx++) {
          const [code, name, credits] = demo.materias[mIdx];
          let materia = (await db.query("SELECT id FROM subjects WHERE code = $1", [code])).rows[0]?.id;
          materia ??= (
            await db.query(
              `INSERT INTO subjects (faculty_id, code, name, credits) VALUES ($1, $2, $3, $4) RETURNING id`,
              [n.id, code, name, credits]
            )
          ).rows[0].id;

          const gs = (
            await db.query(
              `INSERT INTO group_subjects (faculty_id, group_id, subject_id, professor_id, schedule_json)
               VALUES ($1, $2, $3, $4, '[{"day":"Lunes","start":"08:00","end":"10:00"}]')
               ON CONFLICT (group_id, subject_id) DO UPDATE SET professor_id = EXCLUDED.professor_id
               RETURNING id`,
              [n.id, grupo, materia, profesor]
            )
          ).rows[0].id;

          await db.query(
            `INSERT INTO student_enrollments (faculty_id, student_id, group_subject_id)
             SELECT $1, unnest($2::uuid[]), $3 ON CONFLICT DO NOTHING`,
            [n.id, alumnos, gs]
          );

          // Poblar sesiones en 2026-12-03 y 2026-12-06 para la materia principal de cada facultad
          // (y para BDD-161 en Ingeniería) para que las consultas distribuidas devuelvan filas.
          if (mIdx === 0 || code === "BDD-161") {
            for (const fecha of FECHAS_DEMO) {
              const sesionId = (
                await db.query(
                  `INSERT INTO attendance_sessions (faculty_id, group_subject_id, session_date)
                   VALUES ($1, $2, $3::date)
                   ON CONFLICT (group_subject_id, session_date) DO UPDATE SET session_date = EXCLUDED.session_date
                   RETURNING id`,
                  [n.id, gs, fecha]
                )
              ).rows[0].id;

              for (let i = 0; i < alumnos.length; i++) {
                await db.query(
                  `INSERT INTO attendance_records (faculty_id, session_id, student_id, status, remarks)
                   VALUES ($1, $2, $3, $4::attendance_status, $5)
                   ON CONFLICT (session_id, student_id) DO NOTHING`,
                  [n.id, sesionId, alumnos[i], ESTADOS_PATRON[i % ESTADOS_PATRON.length], `Registro demo ${code}`]
                );
              }
            }
          }
        }

        console.log(`✔ Datos de demostración cargados en ${n.id} (académicos + sesiones + contacto en Nodo 3)`);
      } finally {
        await db.end();
      }
    }
  } finally {
    await catalogo.end();
  }
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
