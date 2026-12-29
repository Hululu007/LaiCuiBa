import 'package:shared_preferences/shared_preferences.dart';

/// 协议版本日期，与正文「最后更新」卡片同源。首次启动与协议变更时都按
/// 这个版本强制阅读一遍，阅读完成才写入已接受标记。
///
/// 放在服务层而不是 UI 内容文件里，避免 `UserAgreementStore` 反向依赖界面；
/// 协议正文有任何改动时必须同步更新这里的版本号，否则已同意的用户不会
/// 被要求重新阅读。
const String kUserAgreementVersion = '2026-12-04';

/// 与 BieCuiLe 1.1.9 同名的持久化键。存的是「已完整阅读并同意」的协议版本
/// 日期，而不是一次性的 bool：协议更新日期变化后，下次启动要重新强制阅读，
/// 与协议第 9 节「条款有变化时，应用会在您下次打开时再次展示」一致。
const String kAgreementAcceptedKey = 'agreementAccepted';

/// 首次启动的协议门禁持久化读写。读写都放在这里，方便测试注入或替换。
class UserAgreementStore {
  const UserAgreementStore({this.version = kUserAgreementVersion});

  final String version;

  Future<bool> isAccepted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(kAgreementAcceptedKey) == version;
    } on Object {
      // 读不到偏好时按「未阅读」处理，不让门禁被静默绕过。
      return false;
    }
  }

  Future<void> accept() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(kAgreementAcceptedKey, version);
    } on Object {
      // 写失败只影响下次启动（会再要求阅读一次），不阻断当前会话进入主界面。
    }
  }
}
