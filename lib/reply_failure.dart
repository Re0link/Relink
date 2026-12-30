// Persist only a known category. Provider messages may contain request bodies,
// signed URLs and credentials. Never add them to messages, previews or memory.
enum ReplyFailure {
  rate('回复失败，请求过于频繁', '请求过于频繁，请稍等片刻再重新生成。'),
  auth('回复失败，身份验证未通过', '请检查模型服务的密钥和访问权限。'),
  quota('回复失败，额度不足', '请检查模型服务的余额或可用额度。'),
  context('回复失败，上下文过长', '本次内容超出模型的上下文长度，请缩短消息或压缩对话。'),
  limit('回复中断，已达到输出上限', '模型已达到本次输出上限，已生成的内容会保留。'),
  connection('回复中断，连接异常', '未能完成这次回复，请检查连接后再试。'),
  timeout('回复中断，请求超时', '等待模型响应的时间过长，请稍后重试。'),
  empty('回复失败，未收到内容', '这次没有收到可以显示的回复。'),
  permission('发送失败，权限未确认', '未能确认会话权限，请检查权限设置后再试。'),
  unavailable('回复失败，服务暂不可用', '模型服务暂时不可用，请稍后重试。'),
  failed('模型请求失败', '未能完成这次回复，请检查模型设置或稍后重试。');

  const ReplyFailure(this.summary, this.reason);
  final String summary, reason;

  static ReplyFailure parse(String message) {
    final text = message.toLowerCase();
    bool has(String pattern) => RegExp(pattern).hasMatch(text);
    if (has('quota|balance|billing|余额|额度|402')) return quota;
    if (has('429|rate.limit|too many requests|频繁|限流')) return rate;
    if (has('未确认权限|permission.*confirm')) return permission;
    if (has(
      '401|403|unauthor|forbidden|invalid.api.key|account_signed_out|鉴权|密钥',
    ))
      return auth;
    if (has('context.length|context.window|too many input tokens|上下文'))
      return context;
    if (has('max.tokens|length.limit|输出上限')) return limit;
    if (has('timeout|timed out|超时|504')) return timeout;
    if (has('network|socket|connection|host-exited|连接|网络|transport'))
      return connection;
    if (has('50[023]|overloaded|unavailable|过载')) return unavailable;
    if (has('没有给出可显示|empty.reply')) return empty;
    return failed;
  }
}
