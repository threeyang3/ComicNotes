import { DatabaseSync } from 'node:sqlite';

// Use real SQLite for constraints and triggers. The Worker uses only the
// synchronous SQL cursor API from Durable Object storage.
export function createSql() {
  const sqlite = new DatabaseSync(':memory:', { enableForeignKeyConstraints: true });
  const total = sqlite.prepare('SELECT total_changes() AS n');
  const sql = {
    exec(query, ...bindings) {
      const before = total.get().n;
      // Let SQLite split scripts, including CREATE TRIGGER bodies. The DO
      // binds parameters to, and returns rows from, the last statement.
      let statement = sqlite.prepare(query);
      while (statement.sourceSQL.length < query.trimEnd().length) {
        query = query.slice(statement.sourceSQL.length);
        statement.run();
        statement = sqlite.prepare(query);
      }
      const results = statement.all(...bindings).map(row => ({ ...row }));
      return {
        rowsWritten: total.get().n - before,
        toArray: () => results,
        one() {
          if (results.length !== 1) throw new Error('Expected exactly one row');
          return results[0];
        },
        [Symbol.iterator]: () => results[Symbol.iterator](),
      };
    },
  };
  return { sqlite, sql, close: () => sqlite.close() };
}
