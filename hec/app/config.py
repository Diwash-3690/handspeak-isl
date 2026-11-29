"""Application configuration, defaults, and built-in phrase mappings."""

from pathlib import Path

APP_TITLE = "HandSpeak — Assistive Gesture & Speech Bridge"
APP_VERSION = "2.0.0"

BASE_DIR = Path(__file__).resolve().parent.parent
DATA_DIR = BASE_DIR / "data"
CUSTOM_GESTURES_PATH = DATA_DIR / "custom_gestures.json"

CAMERA_WIDTH = 640
CAMERA_HEIGHT = 480
FRAME_INTERVAL_MS = 30

# Temporal debouncing: gesture must be stable for N frames before triggering,
# and same gesture won't re-trigger within COOLDOWN_SECONDS.
HOLD_FRAMES_REQUIRED = 10
GESTURE_COOLDOWN_SECONDS = 2.5

# Custom landmark KNN matching threshold (normalized Euclidean distance)
CUSTOM_GESTURE_DISTANCE_THRESHOLD = 0.65

# Default TTS settings
DEFAULT_TTS_RATE = 145

# Built-in finger-state gestures: (thumb, index, middle, ring, pinky) -> label
FINGER_GESTURE_MAP: dict[tuple[int, int, int, int, int], str] = {
    (1, 0, 0, 0, 0): "Yes",
    (0, 1, 1, 0, 0): "Peace",
    (0, 1, 1, 1, 1): "Hello",
    (1, 1, 1, 1, 1): "Stop",
    (1, 1, 0, 0, 1): "I Love You",
    (1, 0, 0, 0, 1): "Call Me",
    (0, 1, 0, 0, 0): "Water",
    (0, 0, 0, 0, 0): "No",
    (0, 1, 0, 0, 1): "Help",
    (0, 1, 1, 1, 0): "Thank You",
}

# One-tap quick phrases for immediate assistive communication
QUICK_PHRASES: list[str] = [
    "I need help",
    "Water please",
    "Call a doctor",
    "Yes",
    "No",
    "Thank you",
    "I am in pain",
    "Please wait",
]
