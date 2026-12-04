from __future__ import annotations

from typing import AsyncIterator

from app.models import AppSettings, LLMProvider


class LLMGenerator:
    """Streams generated tokens from Google Gemini or OpenAI-compatible APIs."""

    async def stream_answer(
        self,
        settings: AppSettings,
        system_prompt: str,
        user_prompt: str,
    ) -> AsyncIterator[str]:
        if settings.llm_provider == LLMProvider.GEMINI:
            async for chunk in self._stream_gemini(settings, system_prompt, user_prompt):
                yield chunk
        else:
            async for chunk in self._stream_openai(settings, system_prompt, user_prompt):
                yield chunk

    async def _stream_gemini(
        self,
        settings: AppSettings,
        system_prompt: str,
        user_prompt: str,
    ) -> AsyncIterator[str]:
        api_key = settings.gemini_api_key.strip()
        if not api_key:
            raise RuntimeError("Gemini API key is missing. Add it in Settings.")

        from google import genai
        from google.genai import types

        client = genai.Client(api_key=api_key)
        model_name = settings.gemini_model.strip() or "gemini-2.5-flash"

        stream = await client.aio.models.generate_content_stream(
            model=model_name,
            contents=user_prompt,
            config=types.GenerateContentConfig(
                system_instruction=system_prompt,
                temperature=0.4,
            ),
        )
        async for chunk in stream:
            text = getattr(chunk, "text", None)
            if text:
                yield text

    async def _stream_openai(
        self,
        settings: AppSettings,
        system_prompt: str,
        user_prompt: str,
    ) -> AsyncIterator[str]:
        api_key = settings.openai_api_key.strip()
        if not api_key and not settings.openai_base_url.strip():
            raise RuntimeError("OpenAI-compatible API key is missing. Add it in Settings.")

        from openai import AsyncOpenAI

        client_kwargs: dict = {"api_key": api_key or "local-placeholder"}
        if settings.openai_base_url.strip():
            client_kwargs["base_url"] = settings.openai_base_url.strip()

        client = AsyncOpenAI(**client_kwargs)
        model_name = settings.openai_model.strip() or "gpt-4o-mini"

        try:
            stream = await client.chat.completions.create(
                model=model_name,
                temperature=0.4,
                stream=True,
                messages=[
                    {"role": "system", "content": system_prompt},
                    {"role": "user", "content": user_prompt},
                ],
            )
            async for chunk in stream:
                if not chunk.choices:
                    continue
                delta = chunk.choices[0].delta
                content = getattr(delta, "content", None)
                if content:
                    yield content
        finally:
            await client.close()
