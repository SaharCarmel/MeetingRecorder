"""PyInstaller entry point for the frozen `mt-engine` binary.

This is a thin launcher so PyInstaller has a concrete script to analyze; it just
delegates to the normal CLI (`meeting_transcriber.cli:main`), which reads its
arguments from `sys.argv` exactly like the `meeting-transcriber` console script.
"""

from meeting_transcriber.cli import main

if __name__ == "__main__":
    main()
