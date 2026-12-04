/**
 * Script de migración orquestada para arquitectura distribuida (3 nodos).
 * 1. Aplica db/catalog.sql en el Nodo 3 (catálogo + fragmentos verticales de contacto).
 * 2. Aplica db/faculty.sql y las restricciones CHECK (faculty_id = '<slug>') en TODOS
 *    los nodos de facultad activos registrados en el catálogo.
 * Uso: pnpm run migrate  (o pnpm db:migrate)
 */
import { readFile } from "node:fs/promises";
import path from "node:path";
import { Pool } from "pg";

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

/** Genera SQL idempotente con restricciones CHECK (faculty_id = '<slug>') para garantizar disjunción. */
function sqlDisjuncion(slug: string): string {
  if (!/^[a-z0-9-]+$/.test(slug)) throw new Error(`Slug inválido: ${slug}`);
  return TABLAS_FRAGMENTADAS.map(
    (tabla) => `
DO $$ BEGIN
  ALTER TABLE ${tabla}
    ADD CONSTRAINT chk_${tabla}_faculty_id CHECK (faculty_id = '${slug}');
EXCEPTION WHEN duplicate_object THEN NULL;
END $$;`
  ).join("\n");
}

async function main() {
  // 1. Conectar con el catálogo central (Nodo 3) y aplicar esquema + fragmentos verticales
  const catalogo = new Pool({
    connectionString:
      process.env.CATALOG_DATABASE_URL ?? "postgres://postgres:root_password@100.64.0.3:5432/catalog_db",
  });
  const esquemaCatalogo = await readFile(path.join(process.cwd(), "db", "catalog.sql"), "utf8");
  await catalogo.query(esquemaCatalogo);
  console.log("✔ Catálogo central y fragmentos verticales migrados (catalog_db)");

  const { rows: nodos } = await catalogo.query("SELECT * FROM faculties WHERE is_active = true ORDER BY id");
  await catalogo.end();

  // 2. Aplicar el esquema local y las restricciones CHECK en cada nodo de facultad
  const esquema = await readFile(path.join(process.cwd(), "db", "faculty.sql"), "utf8");
  let fallos = 0;
  for (const n of nodos) {
    const pool = new Pool({
      host: n.db_host,
      port: n.db_port,
      database: n.db_name,
      user: n.db_user,
      password: n.db_password,
      connectionTimeoutMillis: 5000,
    });
    try {
      await pool.query(esquema);
      await pool.query(sqlDisjuncion(n.id));
      console.log(`✔ ${n.id} migrado con restricciones CHECK (${n.db_host}:${n.db_port}/${n.db_name})`);
    } catch (e) {
      fallos++;
      console.error(`✘ ${n.id} falló: ${(e as Error).message}`);
    } finally {
      await pool.end();
    }
  }
  process.exit(fallos ? 1 : 0);
}

main().catch((e) => {
  console.error(e);
  process.exit(1);
});
