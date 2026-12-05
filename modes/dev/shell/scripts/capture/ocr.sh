#!/usr/bin/env bash

# Captura con hyprshot (selección de región) y envía imagen RAW a stdout
ocr_text=$(hyprshot -m region -z -r -s | tesseract -l eng - - 2>/dev/null)

# Comprueba si Tesseract devolvió algo
if [[ -n "${ocr_text//[[:space:]]/}" ]]; then
    # Copia el texto reconocido al portapapeles
    printf '%s' "$ocr_text" | wl-copy
    notify-send -a "Capture" -- "OCR Success" "Text Copied to Clipboard"
else
    notify-send -a "Capture" -- "OCR Failed" "No text recognized or operation failed"
fi
