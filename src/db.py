"""Thin DuckDB helper that executes numbered SQL files from sql/.

C++ mental model:
- DuckDBConnection is like an embedded SQLite handle (`sqlite3*`), running entirely in-process.
- Calling `build_db()` plays back every `.sql` file in `sql/` in sorted order,
  creating views/tables that act as our single source of truth (like compiled headers).
"""

from pathlib import Path
import duckdb

# Project root is one level above src/ (similar to finding argv[0]'s parent dir).
PROJECT_ROOT = Path(__file__).resolve().parent.parent
SQL_DIR = PROJECT_ROOT / "sql"


def build_db(db_path: str = ":memory:", max_sql_prefix: str | None = None) -> duckdb.DuckDBPyConnection:
    """Create a DuckDB connection and run numbered SQL files in order.

    Args:
        db_path: ":memory:" for ephemeral runs, or a file path to persist.
        max_sql_prefix: Optional inclusive prefix filter (e.g. "01" runs 00_*.sql and 01_*.sql).
    """
    con = duckdb.connect(database=db_path)

    # Sort ensures deterministic execution order: 00 -> 01 -> 02 -> ...
    sql_files = sorted(SQL_DIR.glob("*.sql"))
    if not sql_files:
        raise FileNotFoundError(f"No .sql files found in {SQL_DIR}")

    for sql_file in sql_files:
        prefix = sql_file.name.split("_", 1)[0]
        if max_sql_prefix is not None and prefix > max_sql_prefix:
            continue
        # Run SQL relative to PROJECT_ROOT so 'data/...' paths always resolve cleanly.
        sql_text = sql_file.read_text(encoding="utf-8")
        sql_text = sql_text.replace("'data/", f"'{(PROJECT_ROOT / 'data').as_posix()}/")
        con.execute(sql_text)

    return con
