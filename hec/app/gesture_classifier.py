"""Hand landmark normalization, custom few-shot gesture store, and temporal debouncer."""

from __future__ import annotations

import json
import math
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

from app.config import (
    CUSTOM_GESTURE_DISTANCE_THRESHOLD,
    CUSTOM_GESTURES_PATH,
    FINGER_GESTURE_MAP,
    GESTURE_COOLDOWN_SECONDS,
    HOLD_FRAMES_REQUIRED,
)


@dataclass(frozen=True)
class GesturePrediction:
    """Result of classifying a single hand."""

    label: str
    confidence: float
    source: str  # "custom", "builtin", or "unknown"


def normalize_landmarks(lm_list: Sequence[Sequence[float]]) -> list[float]:
    """Normalize 21 hand landmarks relative to wrist (index 0) and palm scale.

    Returns a 63-element flat list [x0, y0, z0, ...]. Raises ValueError if fewer
    than 21 landmarks are provided.
    """
    if len(lm_list) < 21:
        raise ValueError(f"Expected 21 landmarks, got {len(lm_list)}")

    wrist_x, wrist_y = float(lm_list[0][0]), float(lm_list[0][1])
    wrist_z = float(lm_list[0][2]) if len(lm_list[0]) > 2 else 0.0

    # Use distance from wrist (0) to middle finger MCP (9) as scale reference
    mid_x, mid_y = float(lm_list[9][0]), float(lm_list[9][1])
    mid_z = float(lm_list[9][2]) if len(lm_list[9]) > 2 else 0.0
    scale = math.sqrt((mid_x - wrist_x) ** 2 + (mid_y - wrist_y) ** 2 + (mid_z - wrist_z) ** 2)
    if scale < 1e-6:
        scale = 1.0

    normalized: list[float] = []
    for pt in lm_list[:21]:
        px = (float(pt[0]) - wrist_x) / scale
        py = (float(pt[1]) - wrist_y) / scale
        pz = ((float(pt[2]) if len(pt) > 2 else 0.0) - wrist_z) / scale
        normalized.extend((px, py, pz))
    return normalized


def euclidean_distance(vec_a: Sequence[float], vec_b: Sequence[float]) -> float:
    """Compute Euclidean distance between two equal-length feature vectors."""
    return math.sqrt(sum((a - b) ** 2 for a, b in zip(vec_a, vec_b)))


class CustomGestureStore:
    """Persists user-recorded landmark samples and performs nearest-neighbor matching."""

    def __init__(self, storage_path: Path = CUSTOM_GESTURES_PATH) -> None:
        self._path = storage_path
        self._samples: dict[str, list[list[float]]] = {}
        self.load()

    def load(self) -> None:
        if not self._path.exists():
            self._samples = {}
            return
        try:
            raw = json.loads(self._path.read_text(encoding="utf-8"))
            if isinstance(raw, dict):
                self._samples = {
                    str(k): [list(map(float, vec)) for vec in v]
                    for k, v in raw.items()
                    if isinstance(v, list)
                }
        except (OSError, ValueError, TypeError):
            self._samples = {}

    def save(self) -> None:
        self._path.parent.mkdir(parents=True, exist_ok=True)
        self._path.write_text(json.dumps(self._samples, indent=2), encoding="utf-8")

    def add_sample(self, label: str, lm_list: Sequence[Sequence[float]]) -> int:
        """Record a normalized landmark sample for `label`. Returns total samples for label."""
        cleaned = label.strip()
        if not cleaned:
            raise ValueError("Gesture label cannot be empty")
        vec = normalize_landmarks(lm_list)
        self._samples.setdefault(cleaned, []).append(vec)
        self.save()
        return len(self._samples[cleaned])

    def delete_gesture(self, label: str) -> bool:
        if label in self._samples:
            del self._samples[label]
            self.save()
            return True
        return False

    def list_gestures(self) -> dict[str, int]:
        """Return mapping of gesture label -> number of recorded samples."""
        return {label: len(vecs) for label, vecs in self._samples.items()}

    def match(
        self,
        lm_list: Sequence[Sequence[float]],
        threshold: float = CUSTOM_GESTURE_DISTANCE_THRESHOLD,
    ) -> GesturePrediction | None:
        """Return best custom gesture match if within `threshold`, else None."""
        if not self._samples or len(lm_list) < 21:
            return None

        query = normalize_landmarks(lm_list)
        best_label: str | None = None
        best_dist = float("inf")

        for label, vectors in self._samples.items():
            for vec in vectors:
                if len(vec) != len(query):
                    continue
                dist = euclidean_distance(query, vec)
                if dist < best_dist:
                    best_dist = dist
                    best_label = label

        if best_label is not None and best_dist <= threshold:
            confidence = max(0.0, min(1.0, 1.0 - (best_dist / threshold) * 0.5))
            return GesturePrediction(label=best_label, confidence=confidence, source="custom")
        return None


class GestureClassifier:
    """Combines custom few-shot landmark matching with built-in finger-state rules."""

    def __init__(self, custom_store: CustomGestureStore | None = None) -> None:
        self.custom_store = custom_store or CustomGestureStore()

    def classify(
        self,
        fingers: Sequence[int],
        lm_list: Sequence[Sequence[float]] | None = None,
    ) -> GesturePrediction:
        """Classify a hand using custom landmarks first, then built-in rules."""
        if lm_list is not None and len(lm_list) >= 21:
            custom_hit = self.custom_store.match(lm_list)
            if custom_hit is not None:
                return custom_hit

        finger_tuple = tuple(int(bool(f)) for f in fingers[:5])

        # Orientation-aware check: Thumbs Up vs Thumbs Down
        if finger_tuple == (1, 0, 0, 0, 0) and lm_list is not None and len(lm_list) >= 21:
            thumb_tip_y = float(lm_list[4][1])
            thumb_mcp_y = float(lm_list[2][1])
            if thumb_tip_y > thumb_mcp_y + 15:
                return GesturePrediction(label="Thumbs Down", confidence=0.9, source="builtin")
            return GesturePrediction(label="Yes", confidence=0.9, source="builtin")

        label = FINGER_GESTURE_MAP.get(finger_tuple)
        if label is not None:
            return GesturePrediction(label=label, confidence=0.85, source="builtin")

        return GesturePrediction(label="Unknown", confidence=0.0, source="unknown")


class GestureDebouncer:
    """Requires a gesture to be held stably before firing, with per-gesture cooldown."""

    def __init__(
        self,
        hold_frames: int = HOLD_FRAMES_REQUIRED,
        cooldown_seconds: float = GESTURE_COOLDOWN_SECONDS,
    ) -> None:
        self.hold_frames = max(1, hold_frames)
        self.cooldown_seconds = max(0.0, cooldown_seconds)
        self._candidate_label: str | None = None
        self._hold_count: int = 0
        self._last_triggered_label: str | None = None
        self._last_triggered_time: float = 0.0

    @property
    def progress(self) -> float:
        """Current hold progress in [0.0, 1.0]."""
        return min(1.0, self._hold_count / self.hold_frames)

    def reset(self) -> None:
        self._candidate_label = None
        self._hold_count = 0

    def update(self, label: str, now: float | None = None) -> str | None:
        """Feed current frame's label. Returns the triggered label if confirmed, else None."""
        if not label or label == "Unknown":
            self.reset()
            return None

        current_time = time.monotonic() if now is None else now

        # Ignore frames for the same gesture while in cooldown
        if (
            self._last_triggered_label == label
            and (current_time - self._last_triggered_time) < self.cooldown_seconds
        ):
            self._hold_count = 0
            return None

        if label == self._candidate_label:
            self._hold_count += 1
        else:
            self._candidate_label = label
            self._hold_count = 1

        if self._hold_count < self.hold_frames:
            return None

        self._last_triggered_label = label
        self._last_triggered_time = current_time
        self._hold_count = 0  # Reset so next trigger requires another full hold + cooldown
        return label
