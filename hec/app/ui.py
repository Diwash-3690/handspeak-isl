"""Modern accessible CustomTkinter UI for HandSpeak Assistive Bridge."""

from __future__ import annotations

from datetime import datetime
from typing import Any

import customtkinter as ctk
import cv2
from cvzone.HandTrackingModule import HandDetector
from PIL import Image, ImageTk

from app.config import (
    APP_TITLE,
    CAMERA_HEIGHT,
    CAMERA_WIDTH,
    FRAME_INTERVAL_MS,
    QUICK_PHRASES,
)
from app.gesture_classifier import GestureClassifier, GestureDebouncer, GesturePrediction
from app.sentence_builder import SentenceBuilder
from app.speech_service import STTWorker, TTSWorker


class HandSpeakApp(ctk.CTk):
    """Main desktop application window."""

    def __init__(self) -> None:
        super().__init__()

        ctk.set_appearance_mode("dark")
        ctk.set_default_color_theme("blue")

        self.title(APP_TITLE)
        self.geometry("1160x720")
        self.minsize(1020, 640)
        self.protocol("WM_DELETE_WINDOW", self.on_close)

        # Core services
        self.classifier = GestureClassifier()
        self.debouncer = GestureDebouncer()
        self.sentence_builder = SentenceBuilder()
        self.tts = TTSWorker()
        self.stt = STTWorker()

        # Vision state
        self.detector = HandDetector(
            staticMode=False,
            maxHands=2,
            modelComplexity=1,
            detectionCon=0.6,
            minTrackCon=0.6,
        )
        self._cap: cv2.VideoCapture | None = None
        self._camera_running = False
        self._after_id: str | None = None
        self._latest_landmarks: list[list[float]] | None = None
        self._auto_speak_var = ctk.BooleanVar(value=True)
        self._muted_var = ctk.BooleanVar(value=False)

        self._build_layout()
        self._log_system("Ready. Start the camera for sign-to-speech or press Listen for speech-to-text.")

    def _build_layout(self) -> None:
        self.grid_columnconfigure(0, weight=3)
        self.grid_columnconfigure(1, weight=2)
        self.grid_rowconfigure(0, weight=1)

        # ── Left Column: Camera Feed + Gesture HUD + Custom Trainer ──────────
        left_panel = ctk.CTkFrame(self, corner_radius=12)
        left_panel.grid(row=0, column=0, padx=(14, 7), pady=14, sticky="nsew")
        left_panel.grid_rowconfigure(1, weight=1)
        left_panel.grid_columnconfigure(0, weight=1)

        header_left = ctk.CTkFrame(left_panel, fg_color="transparent")
        header_left.grid(row=0, column=0, padx=14, pady=(12, 6), sticky="ew")
        header_left.grid_columnconfigure(0, weight=1)

        ctk.CTkLabel(
            header_left,
            text="Live Vision & Gesture Recognition",
            font=ctk.CTkFont(size=18, weight="bold"),
        ).grid(row=0, column=0, sticky="w")

        self.status_badge = ctk.CTkLabel(
            header_left,
            text="Camera Off",
            fg_color="#334155",
            corner_radius=8,
            padx=10,
            pady=4,
            font=ctk.CTkFont(size=12, weight="bold"),
        )
        self.status_badge.grid(row=0, column=1, sticky="e")

        # Video display
        self.video_label = ctk.CTkLabel(
            left_panel,
            text="Camera is off.\nClick 'Start Camera' below to begin.",
            width=CAMERA_WIDTH,
            height=CAMERA_HEIGHT,
            fg_color="#0f172a",
            corner_radius=10,
            font=ctk.CTkFont(size=15),
        )
        self.video_label.grid(row=1, column=0, padx=14, pady=6, sticky="nsew")

        # Live detection HUD + hold progress bar
        hud_frame = ctk.CTkFrame(left_panel, fg_color="#1e293b", corner_radius=10)
        hud_frame.grid(row=2, column=0, padx=14, pady=(4, 8), sticky="ew")
        hud_frame.grid_columnconfigure(1, weight=1)

        self.detected_label = ctk.CTkLabel(
            hud_frame,
            text="Detected: —",
            font=ctk.CTkFont(size=15, weight="bold"),
        )
        self.detected_label.grid(row=0, column=0, padx=12, pady=8, sticky="w")

        self.hold_progress = ctk.CTkProgressBar(hud_frame, height=12)
        self.hold_progress.set(0)
        self.hold_progress.grid(row=0, column=1, padx=(8, 12), pady=8, sticky="ew")

        # Camera + Custom Gesture Trainer bar
        controls_left = ctk.CTkFrame(left_panel, fg_color="transparent")
        controls_left.grid(row=3, column=0, padx=14, pady=(0, 12), sticky="ew")
        controls_left.grid_columnconfigure(2, weight=1)

        self.camera_btn = ctk.CTkButton(
            controls_left,
            text="Start Camera",
            command=self.toggle_camera,
            height=38,
            font=ctk.CTkFont(size=14, weight="bold"),
        )
        self.camera_btn.grid(row=0, column=0, padx=(0, 8))

        self.auto_speak_switch = ctk.CTkSwitch(
            controls_left,
            text="Auto-Speak",
            variable=self._auto_speak_var,
        )
        self.auto_speak_switch.grid(row=0, column=1, padx=8)

        self.custom_label_entry = ctk.CTkEntry(
            controls_left,
            placeholder_text="Custom sign name (e.g. Coffee)",
            height=38,
        )
        self.custom_label_entry.grid(row=0, column=2, padx=(8, 6), sticky="ew")

        self.capture_btn = ctk.CTkButton(
            controls_left,
            text="Save Custom Sign",
            command=self.capture_custom_gesture,
            height=38,
            fg_color="#0f766e",
            hover_color="#115e59",
        )
        self.capture_btn.grid(row=0, column=3)

        # ── Right Column: Conversation, Sentence Builder & Quick Phrases ─────
        right_panel = ctk.CTkFrame(self, corner_radius=12)
        right_panel.grid(row=0, column=1, padx=(7, 14), pady=14, sticky="nsew")
        right_panel.grid_rowconfigure(1, weight=1)
        right_panel.grid_columnconfigure(0, weight=1)

        # Header + Mute toggle
        header_right = ctk.CTkFrame(right_panel, fg_color="transparent")
        header_right.grid(row=0, column=0, padx=14, pady=(12, 6), sticky="ew")
        header_right.grid_columnconfigure(0, weight=1)

        ctk.CTkLabel(
            header_right,
            text="Two-Way Conversation",
            font=ctk.CTkFont(size=18, weight="bold"),
        ).grid(row=0, column=0, sticky="w")

        self.mute_switch = ctk.CTkSwitch(
            header_right,
            text="Mute TTS",
            variable=self._muted_var,
            command=self._on_mute_toggle,
        )
        self.mute_switch.grid(row=0, column=1, sticky="e")

        # Conversation transcript box
        self.transcript_box = ctk.CTkTextbox(
            right_panel,
            font=ctk.CTkFont(size=14),
            wrap="word",
            state="disabled",
            corner_radius=10,
        )
        self.transcript_box.grid(row=1, column=0, padx=14, pady=6, sticky="nsew")

        # Sentence Builder Box
        sentence_frame = ctk.CTkFrame(right_panel, fg_color="#1e293b", corner_radius=10)
        sentence_frame.grid(row=2, column=0, padx=14, pady=6, sticky="ew")
        sentence_frame.grid_columnconfigure(0, weight=1)

        ctk.CTkLabel(
            sentence_frame,
            text="Sentence Buffer",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#94a3b8",
        ).grid(row=0, column=0, padx=10, pady=(6, 0), sticky="w")

        self.sentence_label = ctk.CTkLabel(
            sentence_frame,
            text="(Signs will build a sentence here)",
            font=ctk.CTkFont(size=15),
            anchor="w",
            wraplength=360,
        )
        self.sentence_label.grid(row=1, column=0, columnspan=3, padx=10, pady=(2, 8), sticky="ew")

        ctk.CTkButton(
            sentence_frame,
            text="Speak Sentence",
            command=self.speak_sentence,
            height=32,
            width=120,
        ).grid(row=2, column=0, padx=(10, 4), pady=(0, 8), sticky="w")

        ctk.CTkButton(
            sentence_frame,
            text="Undo Word",
            command=self.undo_sentence_word,
            height=32,
            width=90,
            fg_color="#475569",
            hover_color="#334155",
        ).grid(row=2, column=1, padx=4, pady=(0, 8))

        ctk.CTkButton(
            sentence_frame,
            text="Clear",
            command=self.clear_sentence,
            height=32,
            width=70,
            fg_color="#475569",
            hover_color="#334155",
        ).grid(row=2, column=2, padx=(4, 10), pady=(0, 8))

        # Quick-tap phrase buttons
        quick_frame = ctk.CTkFrame(right_panel, fg_color="transparent")
        quick_frame.grid(row=3, column=0, padx=14, pady=(4, 6), sticky="ew")
        for col in range(2):
            quick_frame.grid_columnconfigure(col, weight=1)

        ctk.CTkLabel(
            quick_frame,
            text="Quick Phrases (One-Tap)",
            font=ctk.CTkFont(size=12, weight="bold"),
            text_color="#94a3b8",
        ).grid(row=0, column=0, columnspan=2, pady=(0, 4), sticky="w")

        for idx, phrase in enumerate(QUICK_PHRASES):
            r_idx = 1 + (idx // 2)
            c_idx = idx % 2
            ctk.CTkButton(
                quick_frame,
                text=phrase,
                height=32,
                fg_color="#334155",
                hover_color="#475569",
                command=lambda p=phrase: self._trigger_quick_phrase(p),
            ).grid(row=r_idx, column=c_idx, padx=3, pady=3, sticky="ew")

        # Bottom Action Buttons (Speech Recognition + Clear Log)
        actions_right = ctk.CTkFrame(right_panel, fg_color="transparent")
        actions_right.grid(row=4, column=0, padx=14, pady=(6, 12), sticky="ew")
        actions_right.grid_columnconfigure(0, weight=1)

        self.listen_btn = ctk.CTkButton(
            actions_right,
            text="Listen (Speech → Text)",
            command=self.start_speech_recognition,
            height=40,
            fg_color="#2563eb",
            hover_color="#1d4ed8",
            font=ctk.CTkFont(size=14, weight="bold"),
        )
        self.listen_btn.grid(row=0, column=0, padx=(0, 6), sticky="ew")

        ctk.CTkButton(
            actions_right,
            text="Clear Log",
            command=self.clear_transcript,
            height=40,
            width=95,
            fg_color="#475569",
            hover_color="#334155",
        ).grid(row=0, column=1)

    # ── Logging & Sentence Helpers ───────────────────────────────────────────

    def _append_transcript(self, speaker: str, message: str) -> None:
        timestamp = datetime.now().strftime("%H:%M:%S")
        self.transcript_box.configure(state="normal")
        self.transcript_box.insert("end", f"[{timestamp}] {speaker}: {message}\n")
        self.transcript_box.see("end")
        self.transcript_box.configure(state="disabled")

    def _log_system(self, message: str) -> None:
        self._append_transcript("SYSTEM", message)

    def _refresh_sentence_display(self) -> None:
        txt = self.sentence_builder.text()
        self.sentence_label.configure(
            text=txt if txt else "(Signs will build a sentence here)"
        )

    def _on_mute_toggle(self) -> None:
        self.tts.set_muted(self._muted_var.get())

    def _trigger_quick_phrase(self, phrase: str) -> None:
        self._append_transcript("QUICK", phrase)
        self.tts.speak(phrase)

    def speak_sentence(self) -> None:
        txt = self.sentence_builder.text()
        if not txt:
            self._log_system("Sentence buffer is empty.")
            return
        self._append_transcript("SIGN SENTENCE", txt)
        self.tts.speak(txt)

    def undo_sentence_word(self) -> None:
        self.sentence_builder.pop_word()
        self._refresh_sentence_display()

    def clear_sentence(self) -> None:
        self.sentence_builder.clear()
        self._refresh_sentence_display()

    def clear_transcript(self) -> None:
        self.transcript_box.configure(state="normal")
        self.transcript_box.delete("1.0", "end")
        self.transcript_box.configure(state="disabled")

    # ── Speech-to-Text ───────────────────────────────────────────────────────

    def start_speech_recognition(self) -> None:
        if self.stt.is_listening:
            return
        self.listen_btn.configure(state="disabled", text="Listening...")

        def on_status(msg: str) -> None:
            self.after(0, lambda: self.listen_btn.configure(text=msg))

        def on_result(text: str, is_error: bool) -> None:
            def finish() -> None:
                self.listen_btn.configure(state="normal", text="Listen (Speech → Text)")
                if is_error:
                    self._log_system(text)
                else:
                    self._append_transcript("VOICE", text)

            self.after(0, finish)

        self.stt.listen_once(on_status=on_status, on_result=on_result)

    # ── Camera & Vision Loop ─────────────────────────────────────────────────

    def toggle_camera(self) -> None:
        if self._camera_running:
            self.stop_camera()
        else:
            self.start_camera()

    def start_camera(self) -> None:
        if self._camera_running:
            return
        self._cap = cv2.VideoCapture(0)
        if not self._cap.isOpened():
            self._cap.release()
            self._cap = None
            self._log_system("Unable to access webcam (index 0). Check camera permissions.")
            return

        self._cap.set(cv2.CAP_PROP_FRAME_WIDTH, CAMERA_WIDTH)
        self._cap.set(cv2.CAP_PROP_FRAME_HEIGHT, CAMERA_HEIGHT)
        self._camera_running = True
        self.camera_btn.configure(text="Stop Camera", fg_color="#dc2626", hover_color="#b91c1c")
        self.status_badge.configure(text="Camera Live", fg_color="#15803d")
        self.debouncer.reset()
        self._log_system("Camera started. Hold a sign steady to trigger.")
        self._update_frame()

    def stop_camera(self) -> None:
        self._camera_running = False
        if self._after_id is not None:
            self.after_cancel(self._after_id)
            self._after_id = None
        if self._cap is not None:
            self._cap.release()
            self._cap = None
        self._latest_landmarks = None
        self.debouncer.reset()
        self.hold_progress.set(0)
        self.detected_label.configure(text="Detected: —")
        self.camera_btn.configure(text="Start Camera", fg_color="#1f6aa5", hover_color="#144870")
        self.status_badge.configure(text="Camera Off", fg_color="#334155")
        self.video_label.configure(image=None, text="Camera is off.\nClick 'Start Camera' below to begin.")

    def _update_frame(self) -> None:
        if not self._camera_running or self._cap is None:
            return

        success, img = self._cap.read()
        if not success:
            self._log_system("Lost webcam frame.")
            self.stop_camera()
            return

        img = cv2.resize(img, (CAMERA_WIDTH, CAMERA_HEIGHT))
        hands, img = self.detector.findHands(img, draw=True, flipType=True)

        predictions: list[GesturePrediction] = []
        if hands:
            self._latest_landmarks = hands[0].get("lmList")
            for hand in hands:
                fingers = self.detector.fingersUp(hand)
                lm_list = hand.get("lmList")
                predictions.append(self.classifier.classify(fingers, lm_list))
        else:
            self._latest_landmarks = None

        if predictions:
            primary = predictions[0]
            display_labels = " + ".join(
                p.label for p in predictions if p.label != "Unknown"
            ) or "Unknown"
            self.detected_label.configure(
                text=f"Detected: {display_labels} ({primary.source})"
            )

            triggered = self.debouncer.update(primary.label)
            self.hold_progress.set(self.debouncer.progress)

            if triggered is not None:
                self._handle_confirmed_gesture(triggered)
        else:
            self.debouncer.reset()
            self.hold_progress.set(0)
            self.detected_label.configure(text="Detected: No hand")

        img_rgb = cv2.cvtColor(img, cv2.COLOR_BGR2RGB)
        img_pil = Image.fromarray(img_rgb)
        ctk_img = ctk.CTkImage(light_image=img_pil, dark_image=img_pil, size=(CAMERA_WIDTH, CAMERA_HEIGHT))
        self.video_label.configure(image=ctk_img, text="")
        self.video_label.image = ctk_img  # Keep reference

        self._after_id = self.after(FRAME_INTERVAL_MS, self._update_frame)

    def _handle_confirmed_gesture(self, label: str) -> None:
        self._append_transcript("SIGN", label)
        if self.sentence_builder.add_word(label):
            self._refresh_sentence_display()
        if self._auto_speak_var.get():
            self.tts.speak(label)

    def capture_custom_gesture(self) -> None:
        label = self.custom_label_entry.get().strip()
        if not label:
            self._log_system("Enter a custom sign name before saving.")
            return
        if not self._latest_landmarks or len(self._latest_landmarks) < 21:
            self._log_system("Show your hand clearly in the camera first to capture landmarks.")
            return
        count = self.classifier.custom_store.add_sample(label, self._latest_landmarks)
        self._log_system(f"Saved sample #{count} for custom sign '{label}'.")

    def on_close(self) -> None:
        self.stop_camera()
        self.tts.stop()
        self.destroy()
