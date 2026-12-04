from __future__ import annotations

from pathlib import Path

from app.models import (
    AnswerAction,
    AnswerFormat,
    ContextProfileCreate,
    ScriptItemCreate,
    SessionEntry,
    Tone,
)
from app.storage.database import Database


def test_context_profiles_crud_and_active_switching(tmp_path: Path):
    db = Database(tmp_path / "cuevo.db")

    # Seeds 1 default active profile
    initial = db.list_profiles()
    assert len(initial) == 1
    assert initial[0].is_active is True

    custom = db.upsert_profile(
        ContextProfileCreate(
            name="Google L6",
            resume_text="10 years distributed systems",
            jd_text="Large scale storage",
            talking_points="Spanner, consensus",
            tone=Tone.TECHNICAL,
            is_active=True,
        )
    )
    assert custom.is_active is True

    active = db.get_active_profile()
    assert active is not None
    assert active.id == custom.id

    # Switch back to default
    switched = db.set_active_profile(initial[0].id)
    assert switched is not None
    assert switched.is_active is True
    assert db.get_active_profile().id == initial[0].id

    # Deleting non-active profile works cleanly
    assert db.delete_profile(custom.id) is True
    assert len(db.list_profiles()) == 1


def test_session_history_logging_and_search(tmp_path: Path):
    db = Database(tmp_path / "cuevo.db")

    e1 = SessionEntry(
        question="How does consistent hashing work?",
        answer="It maps both servers and keys onto a hash ring.",
        answer_format=AnswerFormat.CUE_CARDS,
        action=AnswerAction.GENERATE,
        tone=Tone.TECHNICAL,
    )
    e2 = SessionEntry(
        question="Describe a conflict with a PM.",
        answer="I aligned on metrics first and ran an A/B test.",
        answer_format=AnswerFormat.NATURAL_FLOW,
        action=AnswerAction.GENERATE,
        tone=Tone.BEHAVIORAL_STAR,
    )
    db.add_session_entry(e1)
    db.add_session_entry(e2)

    all_entries = db.list_session_entries()
    assert len(all_entries) == 2

    filtered = db.list_session_entries(search="consistent hashing")
    assert len(filtered) == 1
    assert filtered[0].id == e1.id

    assert db.delete_session_entry(e1.id) is True
    assert len(db.list_session_entries()) == 1
    assert db.clear_session_entries() == 1
    assert db.list_session_entries() == []


def test_scripts_crud(tmp_path: Path):
    db = Database(tmp_path / "cuevo.db")

    s1 = db.upsert_script(
        ScriptItemCreate(title="Intro Pitch", content="Hello, I am excited to be here.")
    )
    assert s1.title == "Intro Pitch"

    updated = db.upsert_script(
        ScriptItemCreate(
            id=s1.id,
            title="Intro Pitch v2",
            content="Hello everyone, glad to join.",
        )
    )
    assert updated.id == s1.id
    assert updated.title == "Intro Pitch v2"
    assert len(db.list_scripts()) == 1

    assert db.delete_script(s1.id) is True
    assert db.list_scripts() == []
