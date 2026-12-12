import type { SQLiteDatabase } from 'expo-sqlite';

// Add versioned schema migrations here once the accounting requirements are agreed.
export async function initializeDatabase(database: SQLiteDatabase) {
  await database.execAsync('PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;');
}
