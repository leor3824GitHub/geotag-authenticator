-- Run by the database's administrator before each start (see docker-compose.yml), so it must be safe to repeat.
-- Gives the API a role that owns only its own tables. A flaw in the API then cannot run programs on the
-- database server, read its files, or reach other databases, as an administrator could.
SELECT 'CREATE ROLE geotag_app' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'geotag_app') \gexec
ALTER ROLE geotag_app LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS PASSWORD :'app_password';
GRANT USAGE, CREATE ON SCHEMA public TO geotag_app;
CREATE EXTENSION IF NOT EXISTS postgis;

-- Hand over tables that an earlier version created as the administrator. PostGIS keeps its own.
SELECT format('ALTER TABLE public.%I OWNER TO geotag_app', c.relname)
FROM pg_class c
WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND c.relowner <> 'geotag_app'::regrole
  AND NOT EXISTS (SELECT 1 FROM pg_depend d
                  WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e')
\gexec
