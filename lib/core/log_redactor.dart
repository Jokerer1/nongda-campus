/// 脱敏工具：在上报错误日志、崩溃堆栈或写入本地反馈日志前，
/// 清除密码、Cookie、JWT、Token、学号等可能意外混入异常文本的敏感字段。
library;

final RegExp _jwtRe = RegExp(
  r'\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]*\b',
);

final RegExp _tgtCookieRe = RegExp(
  r'\b(TGC|CASTGC|JSESSIONID|SESSION|datalook_reimbursement_token)\s*=\s*[^\s;,&]+',
  caseSensitive: false,
);

final RegExp _headerSecretRe = RegExp(
  r'\b(authorization|cookie|set-cookie|x-auth-token)\s*:\s*[^\r\n]+',
  caseSensitive: false,
);

final RegExp _querySecretRe = RegExp(
  r'([?&])(password|pwd|pass|passwd|token|access_token|id_token|refresh_token|ticket|code|cookie|secret|appkey|idserial|openid|sessionid|jsessionid)=([^&\s#]+)',
  caseSensitive: false,
);

final RegExp _kvSecretRe = RegExp(
  r'(["\x27]?(?:password|pwd|passwd|pass|token|access_token|refresh_token|cookie|secret|appKey|authorization|idserial)["\x27]?\s*[:=]\s*["\x27]?)([^\s",\x27}&;]+)',
  caseSensitive: false,
);

/// 对任意日志或异常文本做敏感信息脱敏。
String redactSensitiveText(String input) {
  if (input.isEmpty) return input;
  var out = input;
  out = out.replaceAllMapped(
    _headerSecretRe,
    (m) => '${m.group(1)}: [REDACTED]',
  );
  out = out.replaceAllMapped(
    _tgtCookieRe,
    (m) => '${m.group(1)}=[REDACTED]',
  );
  out = out.replaceAllMapped(
    _querySecretRe,
    (m) => '${m.group(1)}${m.group(2)}=[REDACTED]',
  );
  out = out.replaceAllMapped(
    _kvSecretRe,
    (m) => '${m.group(1)}[REDACTED]',
  );
  out = out.replaceAll(_jwtRe, '[REDACTED_JWT]');
  return out;
}
