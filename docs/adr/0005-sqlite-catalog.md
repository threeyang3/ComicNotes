# Versioned SQLite catalog

SQLite `PRAGMA user_version` is the migration registry. Version 2 separates
documents, replicas, pages, progress, shelves, and annotation identity. Old
publication/file tables are migrated in one transaction.
