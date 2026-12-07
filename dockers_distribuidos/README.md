# Despliegue Distribuido en 3 Máquinas con Docker + Tailscale VPN

Cada subcarpeta es **100 % independiente**: puedes comprimir y enviar una carpeta distinta a cada compañero para desplegar cada nodo en su propia computadora y conectarlos por **Tailscale**.

| Carpeta | Máquina | Rol | Base de datos | Consultas compatibles |
| :--- | :--- | :--- | :--- | :--- |
| `nodo1-ingenieria/` | **PC 1** | Facultad de Ingeniería | `faculty_ingenieria_db` | `AlternativasConsulta1.sql` |
| `nodo2-medicina/` | **PC 2** | Facultad de Medicina | `faculty_medicina_db` | `AlternativasConsulta2.sql` |
| `nodo3-central-derecho/` | **PC 3** | Sede Central (`catalog_db`) + Derecho | `catalog_db` | `AlternativasConsulta3.sql` |

---

## Paso 1 — Red Malla Tailscale (en las 3 PCs)

1. Instalar **Tailscale** en PC 1, PC 2 y PC 3 e iniciar sesión en la misma *tailnet*.
2. Obtener la IP de cada computadora con:
   ```bash
   tailscale ip -4
   ```
   Anotar las 3 IPs (`NODO1_IP`, `NODO2_IP`, `NODO3_IP`).
3. Confirmar conectividad entre máquinas (`tailscale ping <IP_OTRA_PC>`).
4. En el firewall de cada PC, permitir el puerto `5432/TCP` en la interfaz de Tailscale (`tailscale0` / rango `100.64.0.0/10`).

---

## Paso 2 — Levantar cada nodo con Docker (cada compañero en su carpeta)

En **cada PC**, entrar a su carpeta asignada:

```bash
cp .env.example .env
# (Opcional recomendado) Editar .env y poner TAILSCALE_IP=<su IP de tailscale>
docker compose up -d --wait
```

Los scripts dentro de `init/` se ejecutan automáticamente al iniciar el contenedor por primera vez, creando el esquema fragmentado, las vistas `students_acad` / `students_admin` y las restricciones `CHECK (faculty_id = '<slug>')`.

---

## Paso 3 — Configurar `postgres_fdw` entre los 3 nodos

Una vez que los 3 contenedores estén arriba, ejecutar el script FDW correspondiente reemplazando las IPs por las reales de Tailscale:

### En PC 3 (Nodo 3 — Sede Central + Derecho):
```bash
docker exec -i sapf_nodo3_central_derecho psql -U postgres -d catalog_db \
  -v nodo1_ip=100.64.0.1 \
  -v nodo2_ip=100.64.0.2 \
  -v nodo3_ip=100.64.0.3 \
  -v nodo1_pass=postgres_password \
  -v nodo2_pass=postgres_password \
  < fdw_nodo3.sql
```

### En PC 1 (Nodo 1 — Ingeniería):
```bash
docker exec -i sapf_nodo1_ingenieria psql -U postgres -d faculty_ingenieria_db \
  -v nodo3_ip=100.64.0.3 \
  -v nodo3_port=5432 \
  -v nodo3_pass=root_password \
  < fdw_nodo1.sql
```

### En PC 2 (Nodo 2 — Medicina):
```bash
docker exec -i sapf_nodo2_medicina psql -U postgres -d faculty_medicina_db \
  -v nodo3_ip=100.64.0.3 \
  -v nodo3_port=5432 \
  -v nodo3_pass=root_password \
  < fdw_nodo2.sql
```

---

## Paso 4 — Conectar Next.js y poblar datos de demostración

En la computadora donde corra la aplicación **Next.js (`sapf`)**:

1. Editar `.env.local` apuntando al Nodo 3 por Tailscale:
   ```env
   CATALOG_DATABASE_URL=postgres://postgres:root_password@<NODO3_IP>:5432/catalog_db
   ```
2. Poblar los 3 nodos (incluye `BD-301`, `BDD-161`, `MED-205` y sesiones en `2026-12-03` y `2026-12-06`):
   ```bash
   pnpm run seed
   pnpm dev
   ```
3. Verificar salud de los 3 nodos en `http://localhost:3000/admin/nodos`.

---

## Paso 5 — Ejecutar los Queries Distribuidos y sus Alternativas

- **En PC 1 (`faculty_ingenieria_db`):** ejecutar `db/Querys Distribuidos/AlternativasConsulta1.sql`
- **En PC 2 (`faculty_medicina_db`):** ejecutar `db/Querys Distribuidos/AlternativasConsulta2.sql`
- **En PC 3 (`catalog_db`):** ejecutar `db/Querys Distribuidos/AlternativasConsulta3.sql`

> Descomenta `EXPLAIN (ANALYZE, BUFFERS, VERBOSE)` en cada alternativa para comparar tiempos y el `Remote SQL` transferido por la VPN Tailscale.
