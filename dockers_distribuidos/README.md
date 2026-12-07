# Despliegue Distribuido en 3 Máquinas con Docker + Tailscale VPN

Topología configurada con las **IPs reales de Tailscale**:

| Carpeta | Máquina | IP Tailscale | Base de datos | Puerto | Consultas |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `nodo1-ingenieria/` | **PC 1** | `100.104.58.102` | `faculty_ingenieria_db` | `5432` | `AlternativasConsulta1.sql` |
| `nodo2-medicina/` | **PC 2** | `100.133.55.24` | `faculty_medicina_db` | `5432` | `AlternativasConsulta2.sql` |
| `nodo3-central-derecho/` | **PC 3 (Tú)** | `100.99.227.13` | `catalog_db` | `5432` | `AlternativasConsulta3.sql` |

---

## Requisitos en las 3 computadoras (antes de empezar)

1. **Docker** (Docker Engine en Linux o Docker Desktop en Windows/macOS) instalado y corriendo.
2. **Tailscale** instalado, activo y conectado a la **misma *tailnet*** en las 3 PCs.
   - Probar conectividad desde PC 3:
     ```bash
     tailscale ping 100.104.58.102
     tailscale ping 100.133.55.24
     ```
3. **Puerto `5432` libre en las 3 PCs:**
   - Si en alguna máquina hay un PostgreSQL local u otro contenedor usando el `5432` (por ejemplo `books_heaven_db`), detenerlo antes de levantar el nodo.
4. **Firewall abierto para el puerto `5432/TCP` en la red Tailscale (`100.64.0.0/10`):**
   - **Linux (UFW):**
     ```bash
     sudo ufw allow in on tailscale0 to any port 5432 proto tcp
     ```
   - **Windows (PowerShell como Administrador):**
     ```powershell
     New-NetFirewallRule -DisplayName "SAPF PostgreSQL Tailscale" -Direction Inbound -Protocol TCP -LocalPort 5432 -RemoteAddress 100.64.0.0/10 -Action Allow
     ```
   - **macOS:** permitir conexiones entrantes para Docker Desktop si el firewall está activo.

> **Nota sobre `TAILSCALE_IP` en `.env`:** Dejar `TAILSCALE_IP=0.0.0.0` (valor por defecto) es lo más compatible, especialmente si algún compañero usa Docker Desktop en Windows/macOS. El firewall restringe el acceso únicamente a Tailscale (`100.64.0.0/10`).

---

## Paso 1 — Levantar cada contenedor (en paralelo en las 3 PCs)

Cada persona entra a su carpeta y ejecuta:

```bash
docker compose up -d --wait
```

---

## Paso 2 — Configurar `postgres_fdw` (cuando los 3 contenedores estén arriba)

### En PC 3 (`100.99.227.13` — dentro de `nodo3-central-derecho/`):
```bash
docker exec -i sapf_nodo3_central_derecho psql -U postgres -d catalog_db < fdw_nodo3.sql
```

### En PC 1 (`100.104.58.102` — dentro de `nodo1-ingenieria/`):
```bash
docker exec -i sapf_nodo1_ingenieria psql -U postgres -d faculty_ingenieria_db < fdw_nodo1.sql
```

### En PC 2 (`100.133.55.24` — dentro de `nodo2-medicina/`):
```bash
docker exec -i sapf_nodo2_medicina psql -U postgres -d faculty_medicina_db < fdw_nodo2.sql
```

---

## Paso 3 — Conectar Next.js y poblar los 3 nodos (desde PC 3)

En la raíz del repositorio `sapf`:

1. Configurar `.env.local`:
   ```env
   CATALOG_DATABASE_URL=postgres://postgres:root_password@100.99.227.13:5432/catalog_db
   ```
2. Poblar los 3 nodos remotos y arrancar la app:
   ```bash
   pnpm run seed
   pnpm dev
   ```
3. Abrir `http://localhost:3000/admin/nodos` y confirmar que **Ingeniería (`100.104.58.102`)**, **Medicina (`100.133.55.24`)** y **Derecho (`100.99.227.13`)** aparecen **En línea**.

---

## Paso 4 — Ejecutar los Queries Distribuidos

- **En PC 1 (`100.104.58.102`):** `AlternativasConsulta1.sql` contra `sapf_nodo1_ingenieria` (`faculty_ingenieria_db`).
- **En PC 2 (`100.133.55.24`):** `AlternativasConsulta2.sql` contra `sapf_nodo2_medicina` (`faculty_medicina_db`).
- **En PC 3 (`100.99.227.13`):** `AlternativasConsulta3.sql` contra `sapf_nodo3_central_derecho` (`catalog_db`).
