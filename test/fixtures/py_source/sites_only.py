# -*- coding: utf-8 -*-
"""夹具：导出 SITES 只是自己的元数据，Spider 并不实现 call/wrap。

有些聚合播放源把 SITES 当作站点清单数据（首页胶囊行），整站仍按
homeContent/categoryContent 单站点入口跑。宿主若只看 SITES 就展开，每个
平台都会落到「该 Python 源不支持平台展开」；它应按普通单站点源运行。
"""

from base.spider import Spider as BaseSpider

SITES = [
    {'id': 'alpha', 'name': '甲站'},
    {'id': 'beta', 'name': '乙站'},
]


class Spider(BaseSpider):

    def homeContent(self, filter):
        return {
            'class': [{'type_id': '1', 'type_name': '全部'}],
            'filters': {},
        }
