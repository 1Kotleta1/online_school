-- Выполнять в целевой БД PostgreSQL 17 под ролью с правами чтения.
SELECT current_database() AS database, current_setting('server_version') AS version,
       pg_database_size(current_database()) AS bytes,
       pg_size_pretty(pg_database_size(current_database())) AS size, clock_timestamp() AS measured_at;

SELECT schemaname, count(*) AS tables
FROM pg_tables WHERE schemaname IN ('public', 'archive', 'security')
GROUP BY schemaname ORDER BY schemaname;

SELECT n.nspname AS schema, count(*) FILTER (WHERE p.prokind = 'f') AS functions,
       count(*) FILTER (WHERE p.prokind = 'p') AS procedures
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname IN ('public', 'archive', 'security') AND p.prokind IN ('f', 'p')
  AND NOT EXISTS (
      SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid
        AND d.refclassid = 'pg_extension'::regclass AND d.deptype = 'e'
  )
GROUP BY n.nspname ORDER BY n.nspname;

SELECT 'views' AS metric, count(*) AS value FROM pg_views
WHERE schemaname IN ('public', 'archive', 'security')
UNION ALL
SELECT 'indexes', count(*) FROM pg_indexes WHERE schemaname IN ('public', 'archive', 'security')
UNION ALL
SELECT 'triggers', count(*) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname IN ('public', 'archive', 'security') AND NOT t.tgisinternal;

SELECT 'users' AS metric, count(*) AS value FROM users
UNION ALL SELECT 'active_users', count(*) FROM users WHERE is_active
UNION ALL SELECT 'roles', count(*) FROM roles
UNION ALL SELECT 'courses', count(*) FROM courses
UNION ALL SELECT 'lessons', count(*) FROM lessons
UNION ALL SELECT 'enrollments', count(*) FROM enrollments
UNION ALL SELECT 'homework_submissions', count(*) FROM homework_submissions
UNION ALL SELECT 'certificates', count(*) FROM certificates
UNION ALL SELECT 'payments', count(*) FROM payments
UNION ALL SELECT 'refunds', count(*) FROM refunds
UNION ALL SELECT 'audit_log', count(*) FROM audit_log
UNION ALL SELECT 'backup_success', count(*) FROM backup_history WHERE kind = 'backup' AND status = 'success'
UNION ALL SELECT 'restore_checks_success', count(*) FROM backup_history WHERE kind = 'restore_check' AND status = 'success';

SELECT (SELECT COALESCE(sum(amount), 0) FROM payments WHERE status IN ('paid','refunded'))
       - (SELECT COALESCE(sum(amount), 0) FROM refunds) AS net_revenue;
