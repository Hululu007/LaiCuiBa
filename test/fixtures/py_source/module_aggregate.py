# -*- coding: utf-8 -*-
"""夹具：聚合协议写在模块级函数上，Spider 类是空的（T4 风格）。"""

from base.spider import Spider as BaseSpider

SITES = [
    {'key': 'alpha', 'name': '甲平台'},
    {'key': 'beta', 'name': '乙平台'},
]


class Spider(BaseSpider):
    pass


def site_home(platform):
    return {'class': [{'type_id': platform + '-1', 'type_name': platform + '分区'}]}


def call(platform, method, *args):
    if method == 'homeVideoContent':
        return {'list': [{'vod_id': platform + '@@1', 'vod_name': platform + '推荐'}]}
    if method == 'categoryContent':
        tid, pg, _filter, _extend = args
        return {
            'list': [{'vod_id': platform + '@@2', 'vod_name': platform + '分类'}],
            'page': int(pg),
            'pagecount': 1,
        }
    if method == 'searchContent':
        keyword, _quick, _pg = args
        return {'list': [{'vod_id': platform + '@@3', 'vod_name': keyword}]}
    raise AttributeError('模块级聚合器没有转发 ' + method)


def wrap(platform, items):
    out = []
    for item in items:
        copy = dict(item)
        copy['vod_name'] = platform + ':' + str(copy.get('vod_name', ''))
        out.append(copy)
    return out
