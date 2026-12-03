#!/usr/bin/env python3
"""Guards the user-facing release notes convention."""

from __future__ import annotations

import contextlib
import io
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import ci_release  # noqa: E402


class ReleaseNotesTest(unittest.TestCase):
    def assertRejected(self, body: str) -> None:
        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit):
                ci_release.validate_release_notes(body)

    def test_accepts_plain_user_facing_chinese(self) -> None:
        ci_release.validate_release_notes(
            "### 新增\n- 首页新增一键清理缓存，操作后会自动刷新列表。\n\n"
            "### 修复\n- 修复部分手机上收藏页加载慢的问题。"
        )

    def test_keeps_keep_a_changelog_headings_valid(self) -> None:
        ci_release.validate_release_notes("### Added\n- 新增观看历史的批量删除入口。")

    def test_rejects_english_text(self) -> None:
        self.assertRejected("### Added\n- Fixed a crash in the player.")

    def test_rejects_code_markers_and_internal_names(self) -> None:
        for body in (
            "- 修复 `app_update.dart` 里的判断。",
            "- 调整 lib/services/app_update.dart 的选包逻辑。",
            "- 修复 Flutter 播放器崩溃。",
            "- 详见 https://example.com/issue。",
            "- 修复 autoCheckUpdate 开关无效的问题。",
        ):
            with self.subTest(body=body):
                self.assertRejected(body)

    def test_allows_proper_noun_that_looks_like_camel_case(self) -> None:
        ci_release.validate_release_notes(
            "- 添加 uzVideo 插件清单时会自动挑出能用的影视接口和直播列表。"
        )

    def test_still_rejects_actual_code_identifiers(self) -> None:
        self.assertRejected("- 修复 autoCheckUpdate 开关无效的问题。")

    def test_translates_category_headings_for_the_dialog(self) -> None:
        body = "### Added\n- 新增功能。\n### Fixed\n- 修复问题。"
        self.assertEqual(
            ci_release.user_facing_body(body),
            "### 新增\n- 新增功能。\n### 修复\n- 修复问题。",
        )


if __name__ == "__main__":
    unittest.main()
