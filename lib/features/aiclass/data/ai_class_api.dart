import '../domain/ai_notice.dart';

class AiClassException implements Exception {
  const AiClassException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 教务会话缺失或失效，需要用户重新登录。
class AiClassAuthException extends AiClassException {
  const AiClassAuthException(super.message);
}

/// 网络不可达、超时或响应无法解析。
class AiClassNetworkException extends AiClassException {
  const AiClassNetworkException(super.message);
}

/// AI 课堂返回的业务错误或服务端错误。
class AiClassServiceException extends AiClassException {
  const AiClassServiceException(super.message, {this.code});

  final Object? code;
}

/// AI 课堂只读客户端：列表与详情，不包含任何提交、删除或清除未读接口。
abstract interface class AiClassApi {
  Future<List<AiNotice>> fetchNotices({
    int maxPages = 8,
    void Function(int loaded)? onProgress,
  });

  Future<AiNotice> fetchDetail(AiNotice notice);

  void close();
}

class DisabledAiClassApi implements AiClassApi {
  const DisabledAiClassApi();

  @override
  Future<List<AiNotice>> fetchNotices({
    int maxPages = 8,
    void Function(int loaded)? onProgress,
  }) async {
    throw const AiClassServiceException('AI 课堂同步仅在移动端可用');
  }

  @override
  Future<AiNotice> fetchDetail(AiNotice notice) async {
    throw const AiClassServiceException('AI 课堂同步仅在移动端可用');
  }

  @override
  void close() {}
}
