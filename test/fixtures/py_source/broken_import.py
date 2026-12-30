# -*- coding: utf-8 -*-
"""夹具：模块顶层 import 一个不存在的模块，加载即失败。

用于确认「旧版已展开的源在重新探测失败时保持原配置」，不会被误折叠成
单站点。
"""

import definitely_missing_module_for_probe  # noqa: F401

SITES = [{'key': 'alpha', 'name': '甲平台'}]


class Spider(object):

    def call(self, platform, method, *args):
        return {}

    def wrap(self, platform, items):
        return items
