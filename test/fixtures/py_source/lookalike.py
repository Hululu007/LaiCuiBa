# -*- coding: utf-8 -*-
"""夹具：导出 SITES 做元数据，同时有同名但签名不符的 call/wrap 工具方法。

它们不是聚合协议：call(self, url) 只接一个地址，wrap(self, items) 只包列表。
只按名字判断会把它误当聚合源；按参数签名校验则应继续按单站点跑。
"""

from base.spider import Spider as BaseSpider

SITES = [{'key': 'alpha', 'name': '甲站'}, {'key': 'beta', 'name': '乙站'}]


class Spider(BaseSpider):

    def call(self, url):
        return url

    def wrap(self, items):
        return items

    def homeContent(self, filter):
        return {
            'class': [{'type_id': '1', 'type_name': '全部'}],
            'filters': {},
        }
