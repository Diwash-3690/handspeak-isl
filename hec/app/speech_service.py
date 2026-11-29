"""Non-blocking Text-to-Speech (TTS) and Speech-to-Text (STT) workers."""

from __future__ import annotations

import queue
import threading
from typing import Callable

from app.config import DEFAULT_TTS_RATE


class TTSWorker:
    """Thread-safe offline TTS worker using a background queue."""

    def __init__(self, rate: int = DEFAULT_TTS_RATE) -> None:
        self._queue: queue.Queue[str | None] = queue.Queue()
        self._rate = rate
        self._muted = False
        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._thread = threading.Thread(target=self._run, name="TTSWorker", daemon=True)
        self._thread.start()

    @property
    def muted(self) -> bool:
        with self._lock:
            return self._muted

    def set_muted(self, muted: bool) -> None:
        with self._lock:
            self._muted = muted

    def speak(self, text: str) -> None:
        """Enqueue text to be spoken asynchronously."""
        cleaned = text.strip()
        if not cleaned or self.muted or self._stop_event.is_set():
            return
        # Avoid queueing a huge backlog if many triggers arrive
        if self._queue.qsize() >= 3:
            try:
                self._queue.get_nowait()
            except queue.Empty:
                pass
        self._queue.put(cleaned)

    def stop(self) -> None:
        """Signal the worker thread to exit cleanly."""
        self._stop_event.set()
        self._queue.put(None)
        if self._thread.is_alive():
            self._thread.join(timeout=1.5)

    def _run(self) -> None:
        try:
            import pyttsx3

            engine = pyttsx3.init()
            voices = engine.getProperty("voices") or []
            if len(voices) > 1:
                engine.setProperty("voice", voices[1].id)
            elif len(voices) == 1:
                engine.setProperty("voice", voices[0].id)
            engine.setProperty("rate", self._rate)
        except Exception:
            engine = None

        while not self._stop_event.is_set():
            try:
                item = self._queue.get(timeout=0.5)
            except queue.Empty:
                continue

            if item is None:
                break

            if engine is not None and not self.muted:
                try:
                    engine.say(item)
                    engine.runAndWait()
                except Exception:
                    pass


class STTWorker:
    """Background Speech-to-Text worker that never blocks the UI thread."""

    def __init__(self) -> None:
        self._busy = False
        self._lock = threading.Lock()

    @property
    def is_listening(self) -> bool:
        with self._lock:
            return self._busy

    def listen_once(
        self,
        on_status: Callable[[str], None],
        on_result: Callable[[str, bool], None],
    ) -> bool:
        """Start a one-shot microphone recognition in a daemon thread.

        `on_result(text, is_error)` is called when recognition finishes.
        Returns False if already listening.
        """
        with self._lock:
            if self._busy:
                return False
            self._busy = True

        thread = threading.Thread(
            target=self._recognize_worker,
            args=(on_status, on_result),
            name="STTWorker",
            daemon=True,
        )
        thread.start()
        return True

    def _recognize_worker(
        self,
        on_status: Callable[[str], None],
        on_result: Callable[[str, bool], None],
    ) -> None:
        try:
            import speech_recognition as sr

            recognizer = sr.Recognizer()
            with sr.Microphone() as source:
                on_status("Calibrating mic...")
                recognizer.adjust_for_ambient_noise(source, duration=0.4)
                on_status("Listening... Speak now")
                audio = recognizer.listen(source, timeout=6, phrase_time_limit=10)

            on_status("Transcribing speech...")
            text = recognizer.recognize_google(audio)
            on_result(text, False)
        except ImportError:
            on_result("SpeechRecognition or PyAudio is not installed.", True)
        except Exception as exc:
            msg = str(exc) or exc.__class__.__name__
            if "WaitTimeoutError" in exc.__class__.__name__:
                on_result("No speech detected (timed out).", True)
            elif "UnknownValueError" in exc.__class__.__name__:
                on_result("Could not understand audio.", True)
            elif "RequestError" in exc.__class__.__name__:
                on_result("Speech service unreachable (check internet).", True)
            else:
                on_result(f"Microphone error: {msg}", True)
        finally:
            with self._lock:
                self._busy = False
