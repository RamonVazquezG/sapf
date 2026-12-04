# SAPF · Sistema de Asistencia Universitaria (Base de Datos Distribuida Real)

Next.js (App Router, Cache Components) + **Base de Datos Distribuida (DDBS)** sobre **3 nodos físicos con PostgreSQL nativo**, interconectados mediante **Tailscale VPN (`100.64.0.0/10`)** y transparencia de consultas con **`postgres_fdw`**.

## Arquitectura Distribuida (3 Nodos)

| Nodo Físico | IP Tailscale (Ejemplo) | Rol | Bases de Datos / Fragmentos |
| --- | --- | --- | --- |
| **PC 1 (Nodo 1)** | `100.64.0.1` | Facultad de Ingeniería | `faculty_ingenieria_db` (`faculty_id = 'ingenieria'`) |
| **PC 2 (Nodo 2)** | `100.64.0.2` | Facultad de Medicina | `faculty_medicina_db` (`faculty_id = 'medicina'`) |
| **PC 3 (Nodo 3)** | `100.64.0.3` | Sede Central + Facultad de Derecho | `catalog_db` (`faculties`, `students_contact`, `professors_contact`) + `faculty_derecho_db` (`faculty_id = 'derecho'`) |

### Esquema de Fragmentación

- **Horizontal Primaria:** `degree_programs`, `subjects` (columna `faculty_id` + restricción `CHECK (faculty_id = '<slug>')`).
- **Horizontal Derivada:** `groups`, `group_subjects`, `student_enrollments`, `attendance_sessions`, `attendance_records` (el pase de lista diario es 100% local en cada nodo).
- **Vertical + Híbrida (`students` y `professors`):**
  - Fragmentos académicos locales por facultad: `students_academic`, `professors_academic`.
  - Fragmentos de contacto centralizados en Nodo 3 (`catalog_db`): `students_contact`, `professors_contact`.
  - Escrituras distribuidas con compensación (rollback manual) en `app/actions/admin.ts` y lecturas con estrategia de **semijunta** en `lib/data.ts`.

## Despliegue en 3 Máquinas Físicas (Tailscale VPN)

1. **Red Malla (Tailscale):** Instalar Tailscale en las 3 PCs, unirlas a la misma *tailnet* y ajustar las IPs (`100.64.x.x`) en `db/catalog.sql`, `db/fdw_setup.sql` y `.env.local`.
2. **PostgreSQL Nativo en cada PC:**
   - `postgresql.conf`: `listen_addresses = '*'` y `port = 5432`.
   - `pg_hba.conf`: `host all all 100.64.0.0/10 scram-sha-256`.
   - Firewall: abrir `5432/TCP` únicamente en la interfaz `tailscale0` (Linux: `sudo ufw allow in on tailscale0 to any port 5432 proto tcp`).
3. **Migración, Semilla y FDW:**

```bash
cp .env.example .env.local   # apuntar CATALOG_DATABASE_URL al Nodo 3 (100.64.0.3:5432)
pnpm install
pnpm run migrate             # aplica db/catalog.sql, db/faculty.sql y restricciones CHECK
pnpm run seed                # carga datos de demostración en los 3 nodos + fragmentos verticales
psql "$CATALOG_DATABASE_URL" -f db/fdw_setup.sql   # vistas globales global_students / global_professors
pnpm dev
```

## Estructura

| Ruta | Descripción |
| --- | --- |
| `db/catalog.sql` | Nodo 3: catálogo `faculties` y fragmentos verticales (`students_contact`, `professors_contact`) |
| `db/faculty.sql` | Esquema local de cada nodo de facultad con `faculty_id` y tablas `*_academic` |
| `db/fdw_setup.sql` | Configuración de `postgres_fdw` y vistas globales (`global_students`, `global_professors`) |
| `db/distributed_queries.sql` | 3 consultas distribuidas optimizadas (semijuntas y empuje de selecciones) |
| `lib/db/catalog.ts` | Pool del Nodo 3 (`catalog_db`) |
| `lib/db/nodeResolver.ts` | Pool dinámico por facultad resuelto desde el catálogo |
| `lib/db/migrations.ts` | Migración de nodos nuevos con restricciones `CHECK` y chequeo de salud |
| `lib/data.ts` | Consultas locales y reconstrucción de perfiles vía semijunta |
| `app/actions/` | Acciones de servidor (escritura distribuida con compensación y pase de lista local) |
| `scripts/migrate.ts`, `scripts/seed.ts` | Migración orquestada y datos de ejemplo para los 3 nodos |
