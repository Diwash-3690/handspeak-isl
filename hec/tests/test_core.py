"""Unit tests for landmark normalization, gesture classification, debouncing, and sentence building."""

from pathlib import Path

import pytest

from app.gesture_classifier import (
    CustomGestureStore,
    GestureClassifier,
    GestureDebouncer,
    normalize_landmarks,
)
from app.sentence_builder import SentenceBuilder


def _make_hand_landmarks(offset_x: float = 0.0, offset_y: float = 0.0, scale: float = 1.0) -> list[list[float]]:
    """Generate a synthetic 21-point hand landmark list."""
    pts = []
    for i in range(21):
        pts.append([
            offset_x + (i % 5) * 10.0 * scale,
            offset_y + (i // 5) * 15.0 * scale,
            0.0,
        ])
    # Ensure landmark 9 is non-zero distance from wrist (0)
    pts[9] = [offset_x + 0.0, offset_y - 50.0 * scale, 0.0]
    return pts


def test_normalize_landmarks_is_translation_and_scale_invariant() -> None:
    base = normalize_landmarks(_make_hand_landmarks(offset_x=100, offset_y=200, scale=1.0))
    shifted_scaled = normalize_landmarks(_make_hand_landmarks(offset_x=350, offset_y=40, scale=2.5))
    assert len(base) == 63
    for a, b in zip(base, shifted_scaled):
        assert a == pytest.approx(b, abs=1e-6)


def test_normalize_landmarks_rejects_incomplete_hand() -> None:
    with pytest.raises(ValueError):
        normalize_landmarks([[0, 0, 0]] * 10)


def test_custom_gesture_store_save_load_and_match(tmp_path: Path) -> None:
    store_path = tmp_path / "custom.json"
    store = CustomGestureStore(storage_path=store_path)

    sample = _make_hand_landmarks(offset_x=50, offset_y=50, scale=1.0)
    count = store.add_sample("Coffee", sample)
    assert count == 1
    assert store.list_gestures() == {"Coffee": 1}

    # Reload from disk and match a translated/scaled version of the same pose
    reloaded = CustomGestureStore(storage_path=store_path)
    query = _make_hand_landmarks(offset_x=220, offset_y=120, scale=1.8)
    pred = reloaded.match(query)
    assert pred is not None
    assert pred.label == "Coffee"
    assert pred.source == "custom"
    assert pred.confidence > 0.9

    assert reloaded.delete_gesture("Coffee") is True
    assert reloaded.list_gestures() == {}


def test_classifier_orientation_thumbs_up_vs_down(tmp_path: Path) -> None:
    store = CustomGestureStore(storage_path=tmp_path / "empty.json")
    classifier = GestureClassifier(custom_store=store)

    lm_up = _make_hand_landmarks()
    lm_up[2] = [10.0, 200.0, 0.0]
    lm_up[4] = [10.0, 140.0, 0.0]  # tip above MCP (smaller y)
    assert classifier.classify([1, 0, 0, 0, 0], lm_up).label == "Yes"

    lm_down = _make_hand_landmarks()
    lm_down[2] = [10.0, 200.0, 0.0]
    lm_down[4] = [10.0, 240.0, 0.0]  # tip below MCP (larger y)
    assert classifier.classify([1, 0, 0, 0, 0], lm_down).label == "Thumbs Down"


def test_debouncer_requires_hold_and_respects_cooldown() -> None:
    debouncer = GestureDebouncer(hold_frames=3, cooldown_seconds=2.0)

    assert debouncer.update("Yes", now=0.0) is None
    assert debouncer.update("Yes", now=0.1) is None
    assert debouncer.update("Yes", now=0.2) == "Yes"

    # Within cooldown (now < 2.2), even another 3 frames should not fire
    assert debouncer.update("Yes", now=0.5) is None
    assert debouncer.update("Yes", now=0.6) is None
    assert debouncer.update("Yes", now=0.7) is None

    # After cooldown expires
    assert debouncer.update("Yes", now=2.5) is None
    assert debouncer.update("Yes", now=2.6) is None
    assert debouncer.update("Yes", now=2.7) == "Yes"

    # Switching to Unknown resets progress
    assert debouncer.update("Peace", now=3.0) is None
    assert debouncer.update("Unknown", now=3.1) is None
    assert debouncer.progress == 0.0


def test_sentence_builder() -> None:
    sb = SentenceBuilder(max_words=3)
    assert sb.add_word("Hello") is True
    assert sb.add_word("hello") is False  # consecutive duplicate ignored
    assert sb.add_word("Water") is True
    assert sb.add_word("Please") is True
    assert sb.text() == "Hello Water Please"

    assert sb.add_word("Now") is True
    assert sb.text() == "Water Please Now"

    assert sb.pop_word() == "Now"
    assert sb.text() == "Water Please"
    sb.clear()
    assert sb.text() == ""
