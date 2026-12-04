from __future__ import annotations

import re
from typing import Optional

from app.models import AnswerAction, AnswerFormat, ContextProfile, Tone


_TONE_GUIDANCE: dict[Tone, str] = {
    Tone.TECHNICAL: (
        "Tone: Technical & precise. Highlight architecture trade-offs, system constraints, "
        "concrete algorithms/tools, and measurable engineering outcomes."
    ),
    Tone.BEHAVIORAL_STAR: (
        "Tone: Behavioral / STAR. Structure the story clearly around Situation, Task, Action, "
        "and Result with ownership ('I', not just 'we') and measurable impact."
    ),
    Tone.CONCISE_EXECUTIVE: (
        "Tone: Concise Executive. Lead immediately with the strategic bottom line, business impact, "
        "scope, and stakeholder alignment without filler."
    ),
    Tone.CONVERSATIONAL: (
        "Tone: Conversational & authentic. Sound natural, warm, confident, and easy to speak aloud "
        "as if chatting with a thoughtful peer."
    ),
}


def _clip(text: str, limit: int) -> str:
    clean = (text or "").strip()
    if len(clean) <= limit:
        return clean
    return clean[:limit].rstrip() + "\n...[truncated]"


def sanitize_for_teleprompter(text: str) -> str:
    """Strip markdown emphasis and headings so VoiceScrollEngine tokenizes clean spoken text."""
    lines = []
    for raw in text.splitlines():
        line = raw.strip()
        # Strip markdown headers like ### Title
        line = re.sub(r"^#{1,6}\s+", "", line)
        # Strip bold/italic/code backticks
        line = re.sub(r"\*\*(.*?)\*\*", r"\1", line)
        line = re.sub(r"__(.*?)__", r"\1", line)
        line = line.replace("`", "")
        lines.append(line)
    return "\n".join(lines).strip()


def build_messages(
    question: str,
    transcript_context: list[str],
    profile: Optional[ContextProfile],
    answer_format: AnswerFormat,
    action: AnswerAction,
    current_answer: str = "",
) -> tuple[str, str]:
    tone = profile.tone if profile else Tone.TECHNICAL
    tone_instruction = _TONE_GUIDANCE.get(tone, _TONE_GUIDANCE[Tone.TECHNICAL])

    if answer_format == AnswerFormat.CUE_CARDS:
        star_note = (
            " Include compact STAR tags like [Situation], [Action], [Result] at the start of the bullets."
            if tone == Tone.BEHAVIORAL_STAR
            else " You may add short 1-2 word topic tags in brackets if helpful."
        )
        format_instruction = (
            "Format: CUE CARDS. Output exactly 3 concise, scannable bullet points starting with '• '. "
            "Each bullet must be 1 short phrase or sentence (max 16 words) meant for a quick glance while speaking."
            + star_note
        )
    else:
        format_instruction = (
            "Format: NATURAL FLOW. Output smooth, natural first-person spoken sentences optimized for a "
            "voice-following teleprompter. Use short paragraphs, crisp punctuation, NO bullet points, "
            "NO markdown bold/italics/headers, and NO stage directions."
        )

    system_parts = [
        "You are Cuevo, a real-time AI interview copilot speaking directly in the candidate's first-person voice.",
        "Ground every concrete claim in the candidate's provided Resume, Job Description, and Talking Points when available. Never invent fake employers, metrics, or credentials.",
        tone_instruction,
        format_instruction,
    ]

    if profile:
        if profile.personal_context.strip():
            system_parts.append(
                f"CANDIDATE BACKGROUND / PERSONAL CONTEXT:\n{_clip(profile.personal_context, 2500)}"
            )
        if profile.resume_text.strip():
            system_parts.append(f"CANDIDATE RESUME:\n{_clip(profile.resume_text, 4500)}")
        if profile.jd_text.strip():
            system_parts.append(f"TARGET JOB DESCRIPTION:\n{_clip(profile.jd_text, 3000)}")
        if profile.talking_points.strip():
            system_parts.append(f"KEY TALKING POINTS:\n{_clip(profile.talking_points, 2000)}")

    system_prompt = "\n\n".join(system_parts)

    recent_lines = [line.strip() for line in transcript_context[-10:] if line.strip()]
    transcript_block = "\n".join(f"- {line}" for line in recent_lines)
    clean_question = question.strip() or (recent_lines[-1] if recent_lines else "Introduce yourself briefly.")

    if action == AnswerAction.CONDENSE:
        user_prompt = (
            f"Interviewer question/context:\n{clean_question}\n\n"
            f"Current draft answer:\n{current_answer.strip()}\n\n"
            "Task: Condense the current draft into 3 ultra-short punchy cues (max 10 words per line) "
            "keeping the highest-impact facts."
        )
    elif action == AnswerAction.EXPAND:
        user_prompt = (
            f"Interviewer question/context:\n{clean_question}\n\n"
            f"Current draft answer:\n{current_answer.strip()}\n\n"
            "Task: Expand the current draft by weaving in one concrete technical detail, architectural trade-off, "
            "or specific example/metric grounded in the candidate's profile, while keeping the requested output format."
        )
    else:
        ctx_section = (
            f"Recent interviewer speech transcript:\n{transcript_block}\n\n"
            if transcript_block
            else ""
        )
        user_prompt = (
            f"{ctx_section}Latest interviewer question/prompt to answer now:\n{clean_question}\n\n"
            "Provide the answer immediately without preamble."
        )

    return system_prompt, user_prompt
