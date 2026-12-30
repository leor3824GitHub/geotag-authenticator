"""The web page's Filipino text covers everything it can show."""

import json
import re
from html.parser import HTMLParser

from main import IMAGE_MESSAGES, WEB_PAGE

PAGE = WEB_PAGE.read_text(encoding="utf-8")
TABLE = re.search(r"const FIL = (\{.*?\n\});", PAGE, re.DOTALL)
FIL = json.loads(TABLE[1])
MARKUP, SCRIPT = PAGE.replace(TABLE[0], "").rsplit("<script>", 1)
NOT_TRANSLATED = {"GeoTag Authenticator"}


class Markup(HTMLParser):
    """Collects visible text and labels, and which of them are marked for translation."""

    def __init__(self):
        super().__init__()
        self.stack, self.marked, self.unmarked = [], set(), set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        names = (attrs.get("data-t") or "").split()
        for name in ("aria-label", "alt", "title"):
            if attrs.get(name):
                (self.marked if name in names else self.unmarked).add(attrs[name])
        if tag not in ("meta", "link", "input", "img"):
            self.stack.append("data-t" in attrs and not names)

    def handle_endtag(self, tag):
        self.stack.pop()

    def handle_data(self, data):
        if text := " ".join(data.split()):
            (self.marked if self.stack[-1] else self.unmarked).add(text)


def markup():
    parser = Markup()
    parser.feed(MARKUP[MARKUP.index("<body>"):])
    return parser


def script_text():
    strings = {json.loads(s) for s in re.findall(r'"(?:[^"\\\n]|\\.)*"', re.sub(r"(?m)^\s*//.*$", "", SCRIPT))}
    sentences = {s for s in strings if re.match(r"[A-Z{].* ", s)}
    return (sentences | set(re.findall(r'\bt\("([^"]+)"', SCRIPT))) - NOT_TRANSLATED


def server_text():
    errors = set()
    for name in ("imaging.py", "moderation.py", "ratelimit.py", "signin.py", "uploads.py"):
        source = (WEB_PAGE.parent.parent / "backend" / name).read_text(encoding="utf-8")
        found = set(re.findall(r'api_error\(\d+, "\w+", "([^"]+)"\)', source))
        assert found, name
        errors |= found
    return errors | set(IMAGE_MESSAGES.values())


def test_all_markup_is_marked_for_translation():
    assert not markup().unmarked


def test_every_text_has_a_translation_and_none_is_left_over():
    shown = markup().marked | script_text() | server_text() | {"Zoom in", "Zoom out"}  # Leaflet's buttons
    assert shown - set(FIL) == set()
    assert set(FIL) - shown == set()


def test_translations_keep_the_placeholders():
    for english, filipino in FIL.items():
        assert filipino.strip()
        assert sorted(re.findall(r"\{\w+\}", english)) == sorted(re.findall(r"\{\w+\}", filipino)), english
