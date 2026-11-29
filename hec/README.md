# HandSpeak — Assistive Gesture & Speech Bridge

An accessible, two-way communication desktop application built with Python, OpenCV, MediaPipe (`cvzone`), CustomTkinter, `pyttsx3`, and `SpeechRecognition`.

## Features
- **Sign-to-Speech (Non-blocking):** Real-time hand tracking with temporal debouncing (hold-progress bar + cooldown) and background TTS so the camera feed never freezes.
- **Orientation-Aware & Built-in Signs:** Recognizes *Yes (Thumbs Up)*, *Thumbs Down*, *Peace*, *Hello*, *Stop*, *I Love You*, *Call Me*, *Water*, *No*, *Help*, and *Thank You*.
- **Custom Few-Shot Gesture Trainer:** Show any hand pose to the camera, enter a label, and click **Save Custom Sign** to persist normalized 21-point 3D landmarks to `data/custom_gestures.json`.
- **Sentence Builder & Quick Phrases:** Accumulate signs into a sentence buffer or tap emergency/daily phrases for instant speech.
- **Speech-to-Text:** Background microphone transcription into a timestamped two-way conversation log.

## Local Setup (Windows / Python 3.11)
```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
python main.py
```

## Running Tests
```powershell
pytest
```
