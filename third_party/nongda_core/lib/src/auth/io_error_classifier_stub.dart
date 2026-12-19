class IoErrorClassification {
  const IoErrorClassification(this.code, this.reason);

  final String code;
  final String reason;
}

IoErrorClassification? classifyIoError(Object? cause) => null;
