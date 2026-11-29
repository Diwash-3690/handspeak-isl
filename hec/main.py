"""Entry point for HandSpeak Assistive Gesture & Speech Bridge."""

from app.ui import HandSpeakApp


def main() -> None:
    app = HandSpeakApp()
    app.mainloop()


if __name__ == "__main__":
    main()
