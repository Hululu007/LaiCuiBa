import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 详情页海报上的静音视频预览，照原版 1.1.9 的做法：透明、无手势的
/// WebView 载入本地 HTML，由 YouTube IFrame API 静音播放 TMDB 预告片；
/// 只有收到 `playing` 才淡入盖住海报，`error`（或超时）则保留首张海报。
///
/// 没有网络能直达 YouTube 时它不会报错弹窗，只是安静地退回海报。
class TmdbVideoPreview extends StatefulWidget {
  const TmdbVideoPreview({super.key, required this.videoKey});

  /// TMDB `/videos` 里的 YouTube video key。
  final String videoKey;

  @override
  State<TmdbVideoPreview> createState() => _TmdbVideoPreviewState();
}

class _TmdbVideoPreviewState extends State<TmdbVideoPreview> {
  bool _mount = false;
  bool _playing = false;
  bool _failed = false;
  Timer? _delay;
  Timer? _timeout;

  static final _validKey = RegExp(r'^[A-Za-z0-9_-]{4,32}$');

  static bool get _platformSupported =>
      Platform.isWindows ||
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isMacOS;

  @override
  void initState() {
    super.initState();
    // Widget 测试进程不加载原生插件；测试里也不该向外发 YouTube 请求。
    final underTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (underTest || !_platformSupported || !_validKey.hasMatch(widget.videoKey)) {
      _failed = true;
      return;
    }
    // 先让首帧海报画出来，再挂 WebView 取预览。
    _delay = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() => _mount = true);
      _timeout = Timer(const Duration(seconds: 15), () {
        if (mounted && !_playing) setState(() => _failed = true);
      });
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    _timeout?.cancel();
    super.dispose();
  }

  String _html() {
    // key 已经过严格白名单校验，直接插入 JS 字符串安全。
    return '''<!doctype html><html><head>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
html,body{margin:0;width:100%;height:100%;background:transparent;overflow:hidden}
#p{position:absolute;inset:0;overflow:hidden}
iframe{margin:0;border:0;background:transparent;pointer-events:none;
position:absolute;top:50%;left:50%;
width:177.78vh;height:56.25vw;min-width:100%;min-height:177.78vw;
transform:translate(-50%,-50%)}
</style>
</head><body><div id="p"></div><script>
function report(value){try{window.flutter_inappwebview.callHandler('LcbPreview',value)}catch(e){}}
function onYouTubeIframeAPIReady(){
  new YT.Player('p',{videoId:'${widget.videoKey}',
  playerVars:{autoplay:1,mute:1,controls:0,rel:0,playsinline:1,fs:0,disablekb:1,modestbranding:1,iv_load_policy:3},
  events:{onReady:function(e){try{e.target.mute()}catch(x){};try{e.target.playVideo()}catch(x){}},
  onStateChange:function(e){if(e.data===1)report('playing')},
  onError:function(){report('error')}}})}
</script><script src="https://www.youtube.com/iframe_api"></script></body></html>''';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed || !_mount) return const SizedBox.shrink();
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _playing ? 1 : 0,
        duration: const Duration(milliseconds: 260),
        child: InAppWebView(
          key: ValueKey('tmdb-preview-${widget.videoKey}'),
          initialData: InAppWebViewInitialData(
            data: _html(),
            mimeType: 'text/html',
            encoding: 'utf8',
            baseUrl: WebUri('https://www.youtube.com/'),
          ),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            transparentBackground: true,
            disableContextMenu: true,
            supportZoom: false,
            verticalScrollBarEnabled: false,
            horizontalScrollBarEnabled: false,
            mediaPlaybackRequiresUserGesture: false,
            allowsInlineMediaPlayback: true,
          ),
          onWebViewCreated: (controller) {
            controller.addJavaScriptHandler(
              handlerName: 'LcbPreview',
              callback: (args) {
                final value = args.isNotEmpty ? '${args.first}' : '';
                if (!mounted) return null;
                if (value == 'playing' && !_playing) {
                  _timeout?.cancel();
                  setState(() => _playing = true);
                } else if (value == 'error' && !_failed) {
                  _timeout?.cancel();
                  setState(() {
                    _failed = true;
                    _playing = false;
                  });
                }
                return null;
              },
            );
          },
        ),
      ),
    );
  }
}
