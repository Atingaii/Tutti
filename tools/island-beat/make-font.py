#!/usr/bin/env python3
"""Writes KettuWidgets/Fonts/KettuBeat.ttf, the font that turns the pages in the Dynamic Island.

The system draws a timer's text by itself, once a second, in a Live Activity too. In this font a
timer is only its last digit, and that is a full square when it is even and nothing when it is odd:
a mask that opens and closes every second. Kettu/Surfaces/Cards/Flipbook.swift uses it.

Needs fonttools:  python3 -m venv .venv && .venv/bin/pip install fonttools
Run:              .venv/bin/python tools/island-beat/make-font.py
"""

from pathlib import Path

from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

NAME = "KettuBeat"
EM = 1000
OUT = Path(__file__).resolve().parents[2] / "KettuWidgets/Fonts" / f"{NAME}.ttf"

DIGITS = [f"digit{value}" for value in range(10)]
# Everything else a timer writes takes no room and shows nothing.
EMPTY = {".notdef": None, "space": " ", "colon": ":", "period": ".", "hyphen": "-", "minus": "\u2212", "gone": None}


def glyph(filled):
    pen = TTGlyphPen(None)
    if filled:
        pen.moveTo((0, 0))
        for point in ((0, EM), (EM, EM), (EM, 0)):
            pen.lineTo(point)
        pen.closePath()
    return pen.glyph()


def main():
    order = [*EMPTY, *DIGITS]
    font = FontBuilder(EM, isTTF=True)
    font.setupGlyphOrder(order)
    characters = {ord(text): name for name, text in EMPTY.items() if text}
    font.setupCharacterMap(characters | {ord("0") + value: name for value, name in enumerate(DIGITS)})
    font.setupGlyf({name: glyph(name in DIGITS[::2]) for name in order})
    font.setupHorizontalMetrics({name: (EM if name in DIGITS else 0, 0) for name in order})
    font.setupHorizontalHeader(ascent=EM, descent=0)
    font.setupNameTable(
        {
            "copyright": "KettuAI",
            "familyName": NAME,
            "styleName": "Regular",
            "uniqueFontIdentifier": f"{NAME}-Regular",
            "fullName": NAME,
            "version": "Version 1.0",
            "psName": f"{NAME}-Regular",
        }
    )
    font.setupOS2(sTypoAscender=EM, sTypoDescender=0, sTypoLineGap=0, usWinAscent=EM, usWinDescent=0)
    font.setupPost()
    digits = " ".join(DIGITS)
    # A digit with another digit or a colon after it is not the last one.
    hide = "lookup hide { sub @digit by gone; } hide;"
    rule = "sub @digit' lookup hide [@digit colon];"
    addOpenTypeFeaturesFromString(
        font.font, f"@digit = [{digits}]; {hide} feature ccmp {{ {rule} }} ccmp; feature calt {{ {rule} }} calt;"
    )
    # The same file from the same source.
    font.font["head"].created = font.font["head"].modified = 0
    font.font.recalcTimestamp = False
    OUT.parent.mkdir(parents=True, exist_ok=True)
    font.save(OUT)


if __name__ == "__main__":
    main()
