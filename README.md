# Gutendex - Dockerized

A Dockerized deployment of [Gutendex](https://github.com/garethbjohnson/gutendex), a JSON web API for Project Gutenberg ebook metadata.

## Architecture

```
┌─────────────────────────────────────────────┐
│              frontend network               │
│  ┌──────────────────────────────────────┐   │
│  │           nginx (port 80)            │   │
│  │  · Reverse proxy to Django           │   │
│  │  · Serves static files directly      │   │
│  └──────────────┬───────────────────────┘   │
└─────────────────┼───────────────────────────┘
                  │ backend network
  ┌───────────────┼──────────────────────┐
  │  ┌────────────▼─────────────────┐    │
  │  │   web - Django + Gunicorn    │    │
  │  │   (port 8000, internal only) │    │
  │  └────────────┬─────────────────┘    │
  │  ┌────────────▼─────────────────┐    │
  │  │   db - PostgreSQL 14         │    │
  │  │   (port 5432, internal only) │    │
  │  └──────────────────────────────┘    │
  └──────────────────────────────────────┘
```

**Services:**
- `db` — PostgreSQL 14 (alpine), data persisted via `postgres_data` volume
- `web` — Django 1.11 app served by Gunicorn, handles API requests
- `nginx` — Reverse proxy + static file server, only service exposed to the outside

**Networks:**
- `frontend` — nginx only (public-facing)
- `backend` — nginx + web + db (internal, isolated)

**Volumes:**
- `postgres_data` — PostgreSQL data persistence
- `static_files` — Shared between `web` (writes via collectstatic) and `nginx` (serves)

## How to Run

### First run (builds images and loads catalog data):
```bash
docker compose up --build
```
> The first run takes a few minutes — the catalog (~1000 books) is extracted from `catalog_files/tmp/catalog.tar.bz2` and loaded into PostgreSQL.

### Subsequent runs (data already in DB, fast startup):
```bash
docker compose up -d
```

### Stop (preserves all data):
```bash
docker compose down
```

### Full reset (deletes all data):
```bash
docker compose down -v
```

## Verification

**Backend — should return 14 books:**
```bash
curl "http://localhost/books/?search=arthur%20conan%20doyle"
# Expected: {"count": 14, ...}
```

**Static files served by Nginx (not Django):**
```bash
curl -I http://localhost/static/styles/style.css
# Expected: Server: nginx/x.x.x
```

**Frontend:**
Open `http://localhost` in a browser.

## Key Architectural Decisions

### Multi-stage Dockerfile
The app image uses a two-stage build:
- **Stage 1 (builder):** Installs gcc + libpq-dev to compile `psycopg2` (C extension), creates a virtualenv with all dependencies.
- **Stage 2 (final):** Copies only the virtualenv and app code — no build tools. Result: smaller, more secure image.

### Static Files via Shared Volume
`collectstatic` runs at container startup and writes to `/var/www/gutendex/static/` (a named volume). Nginx mounts the same volume read-only and serves static files directly — verified by `Server: nginx` response header.

### Startup Ordering
`depends_on: condition: service_healthy` ensures the `web` container waits for PostgreSQL to be ready (not just started). The entrypoint script additionally polls for a real DB connection before running migrations.

### Catalog Loading
`updatecatalog` is skipped if books already exist in the database, avoiding a multi-minute re-extraction on every restart. Data persists via the `postgres_data` volume.

### Non-root User
The app runs as `appuser` (UID 1000) inside the container — not as root. Limits blast radius if the app is compromised.

## Image Size

```bash
docker images | grep exam
```
