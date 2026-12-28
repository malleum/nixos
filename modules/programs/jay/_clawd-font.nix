# A one-glyph font holding Clawd, the Claude Code robot, for jay-status.
#
# The bar's text is pango markup, which cannot embed images, and Nerd Fonts has
# no Claude glyph. The outline is simple-icons' claudecode.svg (CC0), all
# straight lines on a 24-unit grid. U+10C1A0 is private use and clear of the
# ranges Nerd Fonts fills. The metrics are JetBrainsMono's, so the glyph does
# not change the bar's line height.
{pkgs}:
pkgs.runCommand "clawd-font" {
  nativeBuildInputs = [(pkgs.python3.withPackages (ps: [ps.fonttools]))];
} ''
  mkdir -p $out/share/fonts/truetype
  python3 ${pkgs.writeText "clawd-font.py" ''
    import sys
    from fontTools.fontBuilder import FontBuilder
    from fontTools.pens.transformPen import TransformPen
    from fontTools.pens.ttGlyphPen import TTGlyphPen
    from fontTools.svgLib.path import parse_path

    PATH = (
        "M21 10.5h3v3h-3v3h-1.5v3H18v-3h-1.5v3H15v-3H9v3H7.5v-3H6v3H4.5v-3H3v-3"
        "H0v-3h3v-6h18Zm-15 0h1.5v-3H6Zm10.5 0H18v-3h-1.5z"
    )
    SCALE = 44  # 24 grid units -> 1056 wide, 660 tall
    MIDDLE = 365  # half of JetBrainsMono's cap height

    glyph = TTGlyphPen(None)
    # SVG y points down; the robot spans y 4.5 to 19.5, centred on 12.
    parse_path(PATH, TransformPen(glyph, (SCALE, 0, 0, -SCALE, 0, MIDDLE + 12 * SCALE)))
    empty = TTGlyphPen(None).glyph()

    font = FontBuilder(1000, isTTF=True)
    font.setupGlyphOrder([".notdef", "clawd"])
    font.setupCharacterMap({0x10C1A0: "clawd"})
    font.setupGlyf({".notdef": empty, "clawd": glyph.glyph()})
    font.setupHorizontalMetrics({".notdef": (600, 0), "clawd": (24 * SCALE, 0)})
    font.setupHorizontalHeader(ascent=1020, descent=-300)
    font.setupNameTable({"familyName": "Clawd", "styleName": "Regular"})
    font.setupOS2(sTypoAscender=1020, sTypoDescender=-300, usWinAscent=1020, usWinDescent=300)
    font.setupPost()
    font.save(sys.argv[1])
  ''} $out/share/fonts/truetype/Clawd.ttf
''
