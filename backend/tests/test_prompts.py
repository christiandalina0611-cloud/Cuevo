from __future__ import annotations

from app.llm.prompts import build_messages, sanitize_for_teleprompter
from app.models import AnswerAction, AnswerFormat, ContextProfile, Tone


def test_build_messages_includes_profile_and_cue_cards_star_tags():
    profile = ContextProfile(
        name="Staff SWE",
        resume_text="Built distributed telemetry pipeline reducing p99 latency by 45%.",
        jd_text="Looking for Staff Backend Engineer experienced in Python and Kafka.",
        talking_points="Emphasize Kafka partitioning and backpressure handling.",
        tone=Tone.BEHAVIORAL_STAR,
    )

    sys_prompt, user_prompt = build_messages(
        question="Tell me about a time you solved a production bottleneck.",
        transcript_context=["Can you walk through your systems background?", "Tell me about a time you solved a production bottleneck."],
        profile=profile,
        answer_format=AnswerFormat.CUE_CARDS,
        action=AnswerAction.GENERATE,
    )

    assert "Behavioral / STAR" in sys_prompt
    assert "CUE CARDS" in sys_prompt
    assert "[Situation]" in sys_prompt
    assert "p99 latency by 45%" in sys_prompt
    assert "Kafka" in sys_prompt
    assert "backpressure" in sys_prompt
    assert "production bottleneck" in user_prompt


def test_build_messages_natural_flow_condense_and_expand():
    profile = ContextProfile(name="Exec", tone=Tone.CONCISE_EXECUTIVE)

    sys_natural, _ = build_messages(
        question="Why our company?",
        transcript_context=[],
        profile=profile,
        answer_format=AnswerFormat.NATURAL_FLOW,
        action=AnswerAction.GENERATE,
    )
    assert "NATURAL FLOW" in sys_natural
    assert "NO bullet points" in sys_natural
    assert "Concise Executive" in sys_natural

    _, user_condense = build_messages(
        question="Explain your caching design.",
        transcript_context=[],
        profile=profile,
        answer_format=AnswerFormat.CUE_CARDS,
        action=AnswerAction.CONDENSE,
        current_answer="We used Redis cluster with read replicas and write-through invalidation.",
    )
    assert "Condense" in user_condense
    assert "Redis cluster" in user_condense

    _, user_expand = build_messages(
        question="Explain your caching design.",
        transcript_context=[],
        profile=profile,
        answer_format=AnswerFormat.NATURAL_FLOW,
        action=AnswerAction.EXPAND,
        current_answer="We added Redis caching.",
    )
    assert "Expand" in user_expand
    assert "We added Redis caching." in user_expand


def test_sanitize_for_teleprompter_strips_markdown():
    raw = "### Answer\n**First point** using `asyncio` and __websockets__."
    cleaned = sanitize_for_teleprompter(raw)
    assert cleaned == "Answer\nFirst point using asyncio and websockets."
