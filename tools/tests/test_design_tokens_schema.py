"""验证 shared/design-tokens/schema.json 严格约束与三端 Token 生成完整性。"""

from __future__ import annotations

import copy
import importlib.util
import json
import unittest
from pathlib import Path

from jsonschema import Draft202012Validator
from jsonschema.exceptions import ValidationError

ROOT = Path(__file__).resolve().parents[2]
TOKENS_DIR = ROOT / "shared/design-tokens"


def load_sync_tokens():
    """加载 tools/sync-tokens.py 模块用于内存级生成校验。"""
    spec = importlib.util.spec_from_file_location("sync_tokens", ROOT / "tools/sync-tokens.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


SYNC_TOKENS = load_sync_tokens()


class DesignTokensSchemaTests(unittest.TestCase):
    """确保 shared/design-tokens 事实源严格满足 schema.json 并在三端完整生成。"""

    @classmethod
    def setUpClass(cls):
        cls.schema = json.loads((TOKENS_DIR / "schema.json").read_text(encoding="utf-8"))
        Draft202012Validator.check_schema(cls.schema)
        cls.validator = Draft202012Validator(cls.schema)
        cls.documents = {
            name: json.loads((TOKENS_DIR / f"{name}.json").read_text(encoding="utf-8"))
            for name in ("palette", "surfaces", "layout", "typography", "icons")
        }

    def test_all_design_token_documents_pass_schema(self):
        for name, doc in self.documents.items():
            with self.subTest(document=name):
                self.validator.validate(doc)

    def test_schema_rejects_invalid_hex_color(self):
        bad_palette = copy.deepcopy(self.documents["palette"])
        bad_palette["semantic"]["success"]["light"] = "#12345"
        with self.assertRaises(ValidationError):
            self.validator.validate(bad_palette)

        bad_palette_chars = copy.deepcopy(self.documents["palette"])
        bad_palette_chars["accentPresets"][0]["hex"] = "#ZZZZZZ"
        with self.assertRaises(ValidationError):
            self.validator.validate(bad_palette_chars)

    def test_schema_rejects_non_positive_layout_and_surface_metrics(self):
        bad_layout = copy.deepcopy(self.documents["layout"])
        bad_layout["margins"]["compact"] = 0
        with self.assertRaises(ValidationError):
            self.validator.validate(bad_layout)

        bad_width = copy.deepcopy(self.documents["layout"])
        bad_width["cards"]["compactCollectionWidth"]["wide"] = -200
        with self.assertRaises(ValidationError):
            self.validator.validate(bad_width)

        bad_surface = copy.deepcopy(self.documents["surfaces"])
        bad_surface["sheet"]["cornerRadius"] = -4
        with self.assertRaises(ValidationError):
            self.validator.validate(bad_surface)

    def test_schema_rejects_empty_or_malformed_icons(self):
        empty_icons = copy.deepcopy(self.documents["icons"])
        empty_icons["icons"] = {}
        with self.assertRaises(ValidationError):
            self.validator.validate(empty_icons)

        bad_symbol = copy.deepcopy(self.documents["icons"])
        bad_symbol["icons"]["tab_discover"]["ohos_symbol"] = "invalid_symbol"
        with self.assertRaises(ValidationError):
            self.validator.validate(bad_symbol)

    def test_generators_emit_expected_tokens_for_all_platforms(self):
        d = self.documents
        swift = SYNC_TOKENS.generate_swift(d["palette"], d["surfaces"], d["layout"], d["icons"], d["typography"])
        kotlin = SYNC_TOKENS.generate_kotlin(d["palette"], d["surfaces"], d["layout"], d["icons"], d["typography"])
        arkts = SYNC_TOKENS.generate_arkts(d["palette"], d["surfaces"], d["layout"], d["icons"], d["typography"])

        for snippet in (
            "static let panelCornerRadius: CGFloat = 24",
            "static let sheetCornerRadius: CGFloat = 28",
            "static let floatingBarCornerRadius: CGFloat = 30",
            "static let floatingBarHeight: CGFloat = 62",
            "static let plusOneButtonSize: CGFloat = 56",
            "static let posterCornerRadius: CGFloat = 13",
            "static let bannerCornerRadius: CGFloat = 15",
            "static let breakpointCompactMax: CGFloat = 600",
            "static let breakpointWideCanvas: CGFloat = 680",
            "static let breakpointCardTwoColumn: CGFloat = 740",
            "static let breakpointTabletSplit: CGFloat = 840",
            "static let breakpointExpandedCanvas: CGFloat = 960",
            "static let posterAspectRatio: CGFloat = 0.6666667",
            "static let bannerAspectRatio: CGFloat = 1.7777778",
            "static let squareAspectRatio: CGFloat = 1.0",
            "static let compactCollectionWidthCompact: CGFloat = 164",
            "static let compactCollectionWidthWide: CGFloat = 200",
            "static let compactCollectionWidthExpanded: CGFloat = 220",
            "static let discoverPosterWidthAccessibilityWide: CGFloat = 168",
            "static let discoverCardWidthAccessibilityWide: CGFloat = 320",
            "static let heroDiscoverPhoneRatio: CGFloat = 0.67",
            "static let heroDetailTabletLandscapeMax: CGFloat = 600",
        ):
            self.assertIn(snippet, swift)

        for snippet in (
            "const val BREAKPOINT_COMPACT_MAX_DP: Float = 600f",
            "const val BREAKPOINT_CARD_TWO_COLUMN_DP: Float = 740f",
            "const val FLOATING_BAR_CORNER_RADIUS_DP: Float = 30f",
            "const val FLOATING_BAR_HEIGHT_DP: Float = 62f",
            "const val PLUS_ONE_BUTTON_SIZE_DP: Float = 56f",
            "const val POSTER_CORNER_RADIUS_DP: Float = 13f",
            "const val BANNER_CORNER_RADIUS_DP: Float = 15f",
            "const val COMPACT_COLLECTION_WIDTH_COMPACT_DP: Float = 164f",
            "const val COMPACT_COLLECTION_WIDTH_WIDE_DP: Float = 200f",
            "const val COMPACT_COLLECTION_WIDTH_EXPANDED_DP: Float = 220f",
            "const val DISCOVER_POSTER_WIDTH_ACCESSIBILITY_WIDE_DP: Float = 168f",
            "const val DISCOVER_CARD_WIDTH_ACCESSIBILITY_WIDE_DP: Float = 320f",
            "const val HERO_DISCOVER_PHONE_RATIO: Float = 0.67f",
            "const val HERO_DETAIL_TABLET_LANDSCAPE_MAX_DP: Float = 600f",
        ):
            self.assertIn(snippet, kotlin)

        for snippet in (
            "static readonly BREAKPOINT_COMPACT_MAX_VP: number = 600;",
            "static readonly BREAKPOINT_CARD_TWO_COLUMN_VP: number = 740;",
            "static readonly POSTER_CORNER_RADIUS_VP: number = 13;",
            "static readonly BANNER_CORNER_RADIUS_VP: number = 15;",
            "static readonly COMPACT_COLLECTION_WIDTH_COMPACT_VP: number = 164;",
            "static readonly COMPACT_COLLECTION_WIDTH_WIDE_VP: number = 200;",
            "static readonly COMPACT_COLLECTION_WIDTH_EXPANDED_VP: number = 220;",
            "static readonly DISCOVER_POSTER_WIDTH_ACCESSIBILITY_WIDE_VP: number = 168;",
            "static readonly DISCOVER_CARD_WIDTH_ACCESSIBILITY_WIDE_VP: number = 320;",
            "static readonly HERO_DISCOVER_PHONE_RATIO: number = 0.67;",
            "static readonly HERO_DETAIL_TABLET_LANDSCAPE_MAX_VP: number = 600;",
        ):
            self.assertIn(snippet, arkts)


if __name__ == "__main__":
    unittest.main()
