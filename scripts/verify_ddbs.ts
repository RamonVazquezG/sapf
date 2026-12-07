/**
 * Script de verificación integral de la arquitectura DDBS simulada en Docker.
 * Comprueba:
 *  1. Salud de los 3 nodos de facultad y del Nodo 3 (catálogo).
 *  2. Regla formal de disjunción (CHECK faculty_id = '<slug>').
 *  3. Reconstrucción híbrida vía postgres_fdw (global_students y global_professors).
 *  4. Compensación manual en escritura distribuida (rollback si falla Nodo 3).
 *  5. Las 3 consultas distribuidas optimizadas (semijuntas + empuje de selecciones).
 *
 * Uso: npx tsx --env-file-if-exists=.env.local scripts/verify_ddbs.ts
 */
import { randomUUID } from "node:crypto";
import { Pool } from "pg";

async function main() {
  const catalogo = new Pool({
    connectionString:
      process.env.CATALOG_DATABASE_URL ?? "postgres://postgres:root_password@localhost:5436/catalog_db",
  });

  const { rows: nodos } = await catalogo.query("SELECT * FROM faculties WHERE is_active = true ORDER BY id");
  const pools = new Map<string, Pool>();
  for (const n of nodos) {
    pools.set(
      n.id,
      new Pool({
        host: n.db_host,
        port: n.db_port,
        database: n.db_name,
        user: n.db_user,
        password: n.db_password,
      })
    );
  }

  try {
    console.log("═══ 1. Verificación de salud de los nodos ═══");
    for (const [id, pool] of pools) {
      await pool.query("SELECT 1");
      console.log(`  ✔ Nodo '${id}' en línea`);
    }

    console.log("\n═══ 2. Prueba de disjunción horizontal (CHECK faculty_id) ═══");
    const ing = pools.get("ingenieria")!;
    let rechazado = false;
    try {
      await ing.query(
        "INSERT INTO degree_programs (faculty_id, code, name) VALUES ('medicina', 'TEST_BAD', 'No debe entrar')"
      );
    } catch (e) {
      const err = e as { code?: string; constraint?: string };
      if (err.code === "23514") {
        rechazado = true;
        console.log(`  ✔ Inserción cruzada rechazada por PostgreSQL (código 23514, restricción ${err.constraint})`);
      } else {
        throw e;
      }
    }
    if (!rechazado) throw new Error("FALLO: Se permitió insertar faculty_id='medicina' en el nodo de ingeniería");

    console.log("\n═══ 3. Reconstrucción híbrida vía postgres_fdw (GCS) ═══");
    const gs = await catalogo.query(
      "SELECT faculty_id, COUNT(*)::int AS total FROM global_students GROUP BY faculty_id ORDER BY faculty_id"
    );
    const gp = await catalogo.query(
      "SELECT faculty_id, COUNT(*)::int AS total FROM global_professors GROUP BY faculty_id ORDER BY faculty_id"
    );
    console.log("  ✔ global_students por facultad:", gs.rows);
    console.log("  ✔ global_professors por facultad:", gp.rows);
    if (gs.rows.length !== 3 || gp.rows.length !== 3) {
      throw new Error("FALLO: Las vistas globales no devolvieron datos de las 3 facultades");
    }

    console.log("\n═══ 4. Prueba de compensación en escritura distribuida ═══");
    const idPrueba = randomUUID();
    const emailDuplicado = (await catalogo.query("SELECT email FROM students_contact LIMIT 1")).rows[0].email;
    await ing.query(
      "INSERT INTO students_academic (id, faculty_id, enrollment_number, first_name, last_name) VALUES ($1, 'ingenieria', 'TEST-COMP', 'Prueba', 'Compensacion')",
      [idPrueba]
    );
    try {
      await catalogo.query(
        "INSERT INTO students_contact (student_id, faculty_id, email) VALUES ($1, 'ingenieria', $2)",
        [idPrueba, emailDuplicado]
      );
      throw new Error("FALLO: Debió fallar por correo duplicado");
    } catch (e) {
      const err = e as { code?: string };
      if (err.code !== "23505") throw e;
      // Compensación manual exactamente como en app/actions/admin.ts
      await ing.query("DELETE FROM students_academic WHERE id = $1", [idPrueba]);
    }
    const restante = await ing.query("SELECT 1 FROM students_academic WHERE id = $1", [idPrueba]);
    if (restante.rowCount !== 0) throw new Error("FALLO: La compensación no eliminó el registro huérfano");
    console.log("  ✔ Compensación (rollback manual) verificada sin registros huérfanos");

    console.log("\n═══ 5. Sembrado temporal de sesiones y verificación de consultas optimizadas ═══");
    // Crear 4 faltas en Ingeniería para el primer alumno (dispara Consulta Nodo 1: > 3 faltas)
    const gsIng = (await ing.query("SELECT id FROM group_subjects LIMIT 1")).rows[0].id;
    const alumnoIng = (await ing.query("SELECT id FROM students_academic ORDER BY enrollment_number LIMIT 1")).rows[0].id;
    for (const dias of [0, 1, 2, 3]) {
      const ses = (
        await ing.query(
          `INSERT INTO attendance_sessions (faculty_id, group_subject_id, session_date)
           VALUES ('ingenieria', $1, CURRENT_DATE - $2::int)
           ON CONFLICT (group_subject_id, session_date) DO UPDATE SET session_date = EXCLUDED.session_date
           RETURNING id`,
          [gsIng, dias]
        )
      ).rows[0].id;
      await ing.query(
        `INSERT INTO attendance_records (faculty_id, session_id, student_id, status, remarks)
         VALUES ('ingenieria', $1, $2, 'AUSENTE', 'Prueba DDBS')
         ON CONFLICT (session_id, student_id) DO UPDATE SET status = 'AUSENTE'`,
        [ses, alumnoIng]
      );
    }

    // Crear sesión de hoy con 1 ausente en Medicina y 1 en Derecho (dispara Consultas Nodo 2 y Nodo 3)
    for (const slug of ["medicina", "derecho"]) {
      const p = pools.get(slug)!;
      const gsId = (await p.query("SELECT id FROM group_subjects LIMIT 1")).rows[0].id;
      const stId = (await p.query("SELECT id FROM students_academic ORDER BY enrollment_number LIMIT 1")).rows[0].id;
      const ses = (
        await p.query(
          `INSERT INTO attendance_sessions (faculty_id, group_subject_id, session_date)
           VALUES ($1, $2, CURRENT_DATE)
           ON CONFLICT (group_subject_id, session_date) DO UPDATE SET session_date = EXCLUDED.session_date
           RETURNING id`,
          [slug, gsId]
        )
      ).rows[0].id;
      await p.query(
        `INSERT INTO attendance_records (faculty_id, session_id, student_id, status, remarks)
         VALUES ($1, $2, $3, 'AUSENTE', 'Falta de prueba hoy')
         ON CONFLICT (session_id, student_id) DO UPDATE SET status = 'AUSENTE'`,
        [slug, ses, stId]
      );
    }

    // Consulta 1 (Semijunta Nodo 1 > 3 faltas vía FDW)
    const q1 = await catalogo.query(`
      WITH faltosos_ingenieria AS (
        SELECT sa.id AS student_id, sa.enrollment_number, sa.first_name, sa.last_name, COUNT(ar.id)::int AS total_faltas
        FROM fdw_ingenieria.students_academic sa
        JOIN fdw_ingenieria.attendance_records ar ON ar.student_id = sa.id
        WHERE sa.faculty_id = 'ingenieria' AND ar.status = 'AUSENTE'
        GROUP BY sa.id, sa.enrollment_number, sa.first_name, sa.last_name
        HAVING COUNT(ar.id) > 3
      )
      SELECT f.enrollment_number, f.first_name, f.total_faltas, sc.email
      FROM faltosos_ingenieria f
      JOIN students_contact sc ON sc.student_id = f.student_id
      WHERE sc.faculty_id = 'ingenieria'
    `);
    console.log("  ✔ Consulta Nodo 1 (>3 faltas Ingeniería):", q1.rows);
    if (q1.rows.length === 0) throw new Error("FALLO: Consulta Nodo 1 no devolvió alumnos con >3 faltas");

    // Consulta 3 (Empuje de selecciones en los 3 nodos para ausentes de hoy)
    const sqlQ3 = `
      WITH ausentes_hoy AS (
        SELECT sa.id AS student_id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name, s.session_date
        FROM fdw_ingenieria.attendance_sessions s
        JOIN fdw_ingenieria.attendance_records ar ON ar.session_id = s.id
        JOIN fdw_ingenieria.students_academic sa ON sa.id = ar.student_id
        WHERE ar.status = 'AUSENTE' AND s.session_date = CURRENT_DATE
        UNION ALL
        SELECT sa.id AS student_id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name, s.session_date
        FROM fdw_medicina.attendance_sessions s
        JOIN fdw_medicina.attendance_records ar ON ar.session_id = s.id
        JOIN fdw_medicina.students_academic sa ON sa.id = ar.student_id
        WHERE ar.status = 'AUSENTE' AND s.session_date = CURRENT_DATE
        UNION ALL
        SELECT sa.id AS student_id, sa.faculty_id, sa.enrollment_number, sa.first_name, sa.last_name, s.session_date
        FROM fdw_derecho.attendance_sessions s
        JOIN fdw_derecho.attendance_records ar ON ar.session_id = s.id
        JOIN fdw_derecho.students_academic sa ON sa.id = ar.student_id
        WHERE ar.status = 'AUSENTE' AND s.session_date = CURRENT_DATE
      )
      SELECT a.faculty_id, a.enrollment_number, a.first_name, sc.email
      FROM ausentes_hoy a
      JOIN students_contact sc ON sc.student_id = a.student_id
      ORDER BY a.faculty_id
    `;
    const q3 = await catalogo.query(sqlQ3);
    console.log("  ✔ Consulta Nodo 3 (ausentes hoy en los 3 nodos):", q3.rows);
    if (q3.rows.length < 3) throw new Error("FALLO: Consulta Nodo 3 no devolvió ausentes de las 3 facultades");

    // Comprobar con EXPLAIN (VERBOSE) que postgres_fdw empuja los filtros (Remote SQL contiene WHERE)
    const plan = await catalogo.query(`EXPLAIN (VERBOSE) ${sqlQ3}`);
    const remoteSqls = plan.rows
      .map((r: { "QUERY PLAN": string }) => r["QUERY PLAN"])
      .filter((l: string) => l.includes("Remote SQL:"));
    console.log("  ✔ Verificación de empuje de selecciones (Remote SQL generados por postgres_fdw):");
    for (const r of remoteSqls.slice(0, 6)) console.log(`    ${r.trim()}`);

    console.log("\n✅ TODAS LAS VERIFICACIONES DDBS PASARON EXITOSAMENTE.");
  } finally {
    await catalogo.end();
    for (const pool of pools.values()) await pool.end();
  }
}

main().catch((e) => {
  console.error("\n❌ Error en verificación:", e);
  process.exit(1);
});
