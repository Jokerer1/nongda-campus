import 'dart:io';

import 'io_error_classifier_stub.dart';

IoErrorClassification? classifyIoError(Object? cause) {
  if (cause is TlsException) {
    final isCert = cause.toString().contains('CERTIFICATE_VERIFY_FAILED');
    return IoErrorClassification(
      isCert ? 'tls_certificate' : 'tls_handshake',
      isCert ? 'TLS 证书校验失败，请检查设备时间和网络代理' : 'TLS 握手失败，请检查网络代理或网络拦截',
    );
  }
  if (cause is SocketException) {
    final msg = cause.message.toLowerCase();
    if (msg.contains('failed host lookup') ||
        msg.contains('name or service not known') ||
        msg.contains('temporary failure in name resolution') ||
        msg.contains('nodename nor servname')) {
      return const IoErrorClassification('dns_lookup', 'DNS 域名解析失败，请检查 DNS 或网络连接');
    }
    if (msg.contains('connection refused')) {
      return const IoErrorClassification('connection_refused', '服务器或代理拒绝连接');
    }
    if (msg.contains('connection reset') || msg.contains('connection abort')) {
      return const IoErrorClassification('connection_reset', '连接被服务器或中间网络重置');
    }
    if (msg.contains('network is unreachable') || msg.contains('no route to host')) {
      return const IoErrorClassification('network_unreachable', '没有可用的网络路由');
    }
    return const IoErrorClassification('socket_error', '网络连接异常');
  }
  if (cause is HttpException) {
    return const IoErrorClassification('http_connection', 'HTTP 连接异常');
  }
  return null;
}
