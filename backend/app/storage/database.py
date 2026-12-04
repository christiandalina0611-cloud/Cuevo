from __future__ import annotations

from pathlib import Path
import sqlite3
import threading
from typing import Optional

from app.config import DEFAULT_DB_PATH
from app.models import (
    AnswerAction,
    AnswerFormat,
    ContextProfile,
    ContextProfileCreate,
    ScriptItem,
    ScriptItemCreate,
    SessionEntry,
    Tone,
    new_id,
    utc_now_iso,
)


class Database:
    def __init__(self, db_path: Path | None = None) -> None:
        self.db_path = db_path or DEFAULT_DB_PATH
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.RLock()
        self._init_schema()
        self._seed_default_profile()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(str(self.db_path), check_same_thread=False)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode=WAL;")
        conn.execute("PRAGMA synchronous=NORMAL;")
        return conn

    def _init_schema(self) -> None:
        with self._lock:
            with self._connect() as conn:
                conn.executescript(
                    """
                    CREATE TABLE IF NOT EXISTS context_profiles (
                        id TEXT PRIMARY KEY,
                        name TEXT NOT NULL,
                        personal_context TEXT NOT NULL DEFAULT '',
                        resume_text TEXT NOT NULL DEFAULT '',
                        jd_text TEXT NOT NULL DEFAULT '',
                        talking_points TEXT NOT NULL DEFAULT '',
                        tone TEXT NOT NULL DEFAULT 'technical',
                        is_active INTEGER NOT NULL DEFAULT 0,
                        created_at TEXT NOT NULL,
                        updated_at TEXT NOT NULL
                    );

                    CREATE TABLE IF NOT EXISTS session_entries (
                        id TEXT PRIMARY KEY,
                        session_name TEXT NOT NULL DEFAULT 'Interview Session',
                        question TEXT NOT NULL,
                        answer TEXT NOT NULL,
                        answer_format TEXT NOT NULL DEFAULT 'cue_cards',
                        action TEXT NOT NULL DEFAULT 'generate',
                        tone TEXT NOT NULL DEFAULT 'technical',
                        profile_id TEXT,
                        created_at TEXT NOT NULL
                    );

                    CREATE TABLE IF NOT EXISTS scripts (
                        id TEXT PRIMARY KEY,
                        title TEXT NOT NULL,
                        content TEXT NOT NULL DEFAULT '',
                        created_at TEXT NOT NULL,
                        updated_at TEXT NOT NULL
                    );
                    """
                )
                cols = {
                    row["name"]
                    for row in conn.execute("PRAGMA table_info(context_profiles)").fetchall()
                }
                if "personal_context" not in cols:
                    conn.execute(
                        "ALTER TABLE context_profiles ADD COLUMN personal_context TEXT NOT NULL DEFAULT ''"
                    )

    def _seed_default_profile(self) -> None:
        with self._lock:
            profiles = self.list_profiles()
            if not profiles:
                now = utc_now_iso()
                default_profile = ContextProfile(
                    id="default-profile",
                    name="Default Interview Profile",
                    personal_context="",
                    resume_text="",
                    jd_text="",
                    talking_points="",
                    tone=Tone.TECHNICAL,
                    is_active=True,
                    created_at=now,
                    updated_at=now,
                )
                self.upsert_profile(
                    ContextProfileCreate(
                        id=default_profile.id,
                        name=default_profile.name,
                        personal_context=default_profile.personal_context,
                        resume_text=default_profile.resume_text,
                        jd_text=default_profile.jd_text,
                        talking_points=default_profile.talking_points,
                        tone=default_profile.tone,
                        is_active=True,
                    )
                )

    @staticmethod
    def _row_to_profile(row: sqlite3.Row) -> ContextProfile:
        return ContextProfile(
            id=row["id"],
            name=row["name"],
            personal_context=row["personal_context"] if "personal_context" in row.keys() else "",
            resume_text=row["resume_text"],
            jd_text=row["jd_text"],
            talking_points=row["talking_points"],
            tone=Tone(row["tone"]),
            is_active=bool(row["is_active"]),
            created_at=row["created_at"],
            updated_at=row["updated_at"],
        )

    @staticmethod
    def _row_to_session(row: sqlite3.Row) -> SessionEntry:
        return SessionEntry(
            id=row["id"],
            session_name=row["session_name"],
            question=row["question"],
            answer=row["answer"],
            answer_format=AnswerFormat(row["answer_format"]),
            action=AnswerAction(row["action"]),
            tone=Tone(row["tone"]),
            profile_id=row["profile_id"],
            created_at=row["created_at"],
        )

    @staticmethod
    def _row_to_script(row: sqlite3.Row) -> ScriptItem:
        return ScriptItem(
            id=row["id"],
            title=row["title"],
            content=row["content"],
            created_at=row["created_at"],
            updated_at=row["updated_at"],
        )

    # --- Context Profiles ---

    def list_profiles(self) -> list[ContextProfile]:
        with self._lock:
            with self._connect() as conn:
                rows = conn.execute(
                    "SELECT * FROM context_profiles ORDER BY is_active DESC, updated_at DESC"
                ).fetchall()
                return [self._row_to_profile(r) for r in rows]

    def get_profile(self, profile_id: str) -> Optional[ContextProfile]:
        with self._lock:
            with self._connect() as conn:
                row = conn.execute(
                    "SELECT * FROM context_profiles WHERE id = ?", (profile_id,)
                ).fetchone()
                return self._row_to_profile(row) if row else None

    def get_active_profile(self) -> Optional[ContextProfile]:
        with self._lock:
            with self._connect() as conn:
                row = conn.execute(
                    "SELECT * FROM context_profiles WHERE is_active = 1 LIMIT 1"
                ).fetchone()
                if row:
                    return self._row_to_profile(row)
                fallback = conn.execute(
                    "SELECT * FROM context_profiles ORDER BY updated_at DESC LIMIT 1"
                ).fetchone()
                return self._row_to_profile(fallback) if fallback else None

    def upsert_profile(self, payload: ContextProfileCreate) -> ContextProfile:
        with self._lock:
            now = utc_now_iso()
            profile_id = payload.id or new_id("profile")
            existing = self.get_profile(profile_id)
            created_at = existing.created_at if existing else now
            active_flag = 1 if payload.is_active else 0

            with self._connect() as conn:
                if active_flag:
                    conn.execute("UPDATE context_profiles SET is_active = 0")

                conn.execute(
                    """
                    INSERT INTO context_profiles (
                        id, name, personal_context, resume_text, jd_text, talking_points,
                        tone, is_active, created_at, updated_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        name = excluded.name,
                        personal_context = excluded.personal_context,
                        resume_text = excluded.resume_text,
                        jd_text = excluded.jd_text,
                        talking_points = excluded.talking_points,
                        tone = excluded.tone,
                        is_active = excluded.is_active,
                        updated_at = excluded.updated_at
                    """,
                    (
                        profile_id,
                        payload.name.strip() or "Untitled Profile",
                        payload.personal_context,
                        payload.resume_text,
                        payload.jd_text,
                        payload.talking_points,
                        payload.tone.value,
                        active_flag,
                        created_at,
                        now,
                    ),
                )
            result = self.get_profile(profile_id)
            assert result is not None
            return result

    def set_active_profile(self, profile_id: str) -> Optional[ContextProfile]:
        with self._lock:
            existing = self.get_profile(profile_id)
            if not existing:
                return None
            with self._connect() as conn:
                conn.execute("UPDATE context_profiles SET is_active = 0")
                conn.execute(
                    "UPDATE context_profiles SET is_active = 1, updated_at = ? WHERE id = ?",
                    (utc_now_iso(), profile_id),
                )
            return self.get_profile(profile_id)

    def delete_profile(self, profile_id: str) -> bool:
        with self._lock:
            with self._connect() as conn:
                cur = conn.execute(
                    "DELETE FROM context_profiles WHERE id = ?", (profile_id,)
                )
                deleted = cur.rowcount > 0
                if deleted:
                    active = conn.execute(
                        "SELECT id FROM context_profiles WHERE is_active = 1 LIMIT 1"
                    ).fetchone()
                    if not active:
                        first = conn.execute(
                            "SELECT id FROM context_profiles ORDER BY updated_at DESC LIMIT 1"
                        ).fetchone()
                        if first:
                            conn.execute(
                                "UPDATE context_profiles SET is_active = 1 WHERE id = ?",
                                (first["id"],),
                            )
                return deleted

    # --- Session History ---

    def add_session_entry(self, entry: SessionEntry) -> SessionEntry:
        with self._lock:
            with self._connect() as conn:
                conn.execute(
                    """
                    INSERT INTO session_entries (
                        id, session_name, question, answer, answer_format,
                        action, tone, profile_id, created_at
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    (
                        entry.id,
                        entry.session_name,
                        entry.question,
                        entry.answer,
                        entry.answer_format.value,
                        entry.action.value,
                        entry.tone.value,
                        entry.profile_id,
                        entry.created_at,
                    ),
                )
            return entry

    def list_session_entries(
        self, search: Optional[str] = None, limit: int = 100
    ) -> list[SessionEntry]:
        with self._lock:
            with self._connect() as conn:
                if search and search.strip():
                    term = f"%{search.strip()}%"
                    rows = conn.execute(
                        """
                        SELECT * FROM session_entries
                        WHERE question LIKE ? OR answer LIKE ? OR session_name LIKE ?
                        ORDER BY created_at DESC
                        LIMIT ?
                        """,
                        (term, term, term, limit),
                    ).fetchall()
                else:
                    rows = conn.execute(
                        "SELECT * FROM session_entries ORDER BY created_at DESC LIMIT ?",
                        (limit,),
                    ).fetchall()
                return [self._row_to_session(r) for r in rows]

    def delete_session_entry(self, entry_id: str) -> bool:
        with self._lock:
            with self._connect() as conn:
                cur = conn.execute(
                    "DELETE FROM session_entries WHERE id = ?", (entry_id,)
                )
                return cur.rowcount > 0

    def clear_session_entries(self) -> int:
        with self._lock:
            with self._connect() as conn:
                cur = conn.execute("DELETE FROM session_entries")
                return cur.rowcount

    # --- Studio Scripts ---

    def list_scripts(self) -> list[ScriptItem]:
        with self._lock:
            with self._connect() as conn:
                rows = conn.execute(
                    "SELECT * FROM scripts ORDER BY updated_at DESC"
                ).fetchall()
                return [self._row_to_script(r) for r in rows]

    def upsert_script(self, payload: ScriptItemCreate) -> ScriptItem:
        with self._lock:
            now = utc_now_iso()
            script_id = payload.id or new_id("script")
            with self._connect() as conn:
                existing = conn.execute(
                    "SELECT created_at FROM scripts WHERE id = ?", (script_id,)
                ).fetchone()
                created_at = existing["created_at"] if existing else now
                title = payload.title.strip() or "Untitled Script"
                conn.execute(
                    """
                    INSERT INTO scripts (id, title, content, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        title = excluded.title,
                        content = excluded.content,
                        updated_at = excluded.updated_at
                    """,
                    (script_id, title, payload.content, created_at, now),
                )
                row = conn.execute(
                    "SELECT * FROM scripts WHERE id = ?", (script_id,)
                ).fetchone()
                assert row is not None
                return self._row_to_script(row)

    def delete_script(self, script_id: str) -> bool:
        with self._lock:
            with self._connect() as conn:
                cur = conn.execute("DELETE FROM scripts WHERE id = ?", (script_id,))
                return cur.rowcount > 0
