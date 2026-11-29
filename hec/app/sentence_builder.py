"""Sentence builder for accumulating recognized signs into spoken phrases."""

from __future__ import annotations


class SentenceBuilder:
    """Maintains a buffer of recognized words/signs and formats them into a sentence."""

    def __init__(self, max_words: int = 30) -> None:
        self._words: list[str] = []
        self._max_words = max_words

    @property
    def words(self) -> list[str]:
        return list(self._words)

    def add_word(self, word: str, allow_repeat: bool = False) -> bool:
        """Append a word to the buffer unless it duplicates the immediately preceding word."""
        cleaned = word.strip()
        if not cleaned:
            return False
        if not allow_repeat and self._words and self._words[-1].lower() == cleaned.lower():
            return False
        if len(self._words) >= self._max_words:
            self._words.pop(0)
        self._words.append(cleaned)
        return True

    def pop_word(self) -> str | None:
        """Remove and return the last word, or None if empty."""
        if not self._words:
            return None
        return self._words.pop()

    def clear(self) -> None:
        """Clear all buffered words."""
        self._words.clear()

    def text(self) -> str:
        """Return the formatted sentence string."""
        return " ".join(self._words)
