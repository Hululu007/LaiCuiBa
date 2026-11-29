import 'package:flutter/painting.dart' show PaintingBinding;

/// 网络海报/头像走的是 Flutter 的进程内图片缓存（`Image.network`），不是磁盘
/// 文件。「清除图片缓存」因此读真正的 imageCache，而不是摆一个假的 0 KB。
class ImageCacheStats {
  int get bytes => PaintingBinding.instance.imageCache.currentSizeBytes;

  int get count => PaintingBinding.instance.imageCache.currentSize;

  /// 清掉已完成和正在使用的图片，返回清理前占用的字节数用于提示。
  int clear() {
    final before = bytes;
    final cache = PaintingBinding.instance.imageCache;
    cache.clear();
    cache.clearLiveImages();
    return before;
  }
}
