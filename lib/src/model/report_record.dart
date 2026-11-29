/// 举报记录与处理进度模型。
///
/// 对齐 `tieba.baidu.com` 只读 H5 JSON 接口：
/// - `/mg/o/complaint/wise/view`（列表）
/// - `/mg/o/complaint/wise/detail`（详情 / 进度）
///
/// 界面只消费本文件定义的类型化模型，不直接读取原始 Map 字段。
library;

/// 举报记录列表页签。
enum TiebaReportRecordTab {
  /// 已受理（`done=1`，官方默认页签）。
  accepted(1, '已受理'),

  /// 受理中（`done=0`）。
  processing(0, '受理中');

  const TiebaReportRecordTab(this.doneParam, this.label);

  /// 列表查询参数 `done` 的协议值。
  final int doneParam;

  /// 页签展示名称。
  final String label;
}

/// 被举报对象类型（`obj_type`）。
enum TiebaReportObjectType {
  /// `1`：主题贴。
  thread(1, '主题贴'),

  /// `2`：回复贴。
  reply(2, '回复贴'),

  /// `3`：用户。
  user(3, '用户'),

  /// `4`：用户相关内容（官方列表同样显示为「用户」）。
  userContent(4, '用户'),

  /// `5`：群聊消息。
  groupMessage(5, '群聊消息'),

  /// 未在已知枚举内的服务端取值，保留原始编号以便兜底展示。
  unknown(0, '其他内容');

  const TiebaReportObjectType(this.code, this.label);

  final int code;

  /// 列表卡片中展示的标准化对象标签。
  final String label;

  /// 官方进度页仅对主题贴与回复贴展示内容片段。
  bool get showsContentOnProgress =>
      this == TiebaReportObjectType.thread ||
      this == TiebaReportObjectType.reply;

  static TiebaReportObjectType fromCode(int code) {
    return switch (code) {
      1 => TiebaReportObjectType.thread,
      2 => TiebaReportObjectType.reply,
      3 => TiebaReportObjectType.user,
      4 => TiebaReportObjectType.userContent,
      5 => TiebaReportObjectType.groupMessage,
      _ => TiebaReportObjectType.unknown,
    };
  }
}

/// 举报摘要内容片段类型（`complaint_content[].type`）。
enum TiebaReportSegmentType {
  /// `0`：文本片段。
  text,

  /// `2`：表情。
  emoticon,

  /// `3`：图片（列表与详情渲染为 `[图片]`）。
  image,

  /// 未知片段类型。
  unknown;

  static TiebaReportSegmentType fromCode(int code) {
    return switch (code) {
      0 => TiebaReportSegmentType.text,
      2 => TiebaReportSegmentType.emoticon,
      3 => TiebaReportSegmentType.image,
      _ => TiebaReportSegmentType.unknown,
    };
  }
}

/// 举报摘要内容片段。
class TiebaReportRecordSegment {
  const TiebaReportRecordSegment({
    required this.type,
    this.text = '',
    this.src = '',
  });

  final TiebaReportSegmentType type;
  final String text;
  final String src;
}

/// 单条举报记录概要（列表页条目）。
class TiebaReportRecord {
  const TiebaReportRecord({
    required this.complaintId,
    required this.objectType,
    this.rawObjectType = 0,
    this.complaintTime,
    this.complaintReason = '',
    this.complaintResult = 0,
    this.complaintedUserName = '',
    this.complaintedAvatar = '',
    this.content = const <TiebaReportRecordSegment>[],
    this.contentPic = '',
    this.isVideoThread = false,
  });

  /// 举报记录 ID（按字符串保存，避免长数字溢出）。
  final String complaintId;

  /// 标准化被举报对象类型。
  final TiebaReportObjectType objectType;

  /// 服务端原始 `obj_type` 数值。
  final int rawObjectType;

  /// 举报时间（从 Unix 秒转换）。
  final DateTime? complaintTime;

  /// 举报原因文案。
  final String complaintReason;

  /// 服务端 `complaint_result`：在「已受理」页签中 `1` 显示成功图标，其他值显示失败图标。
  final int complaintResult;

  /// 被举报用户名（保留接口字段语义）。
  final String complaintedUserName;

  /// 被举报用户头像。
  final String complaintedAvatar;

  /// 主题贴 / 回复贴摘要片段数组。
  final List<TiebaReportRecordSegment> content;

  /// 列表卡片预览图 URL。
  final String contentPic;

  /// 视频帖标志（`is_video_thread == 1`）。
  final bool isVideoThread;
}

/// 举报记录列表分页结果。
class TiebaReportRecordPage {
  const TiebaReportRecordPage({
    this.records = const <TiebaReportRecord>[],
    this.total = 0,
    this.userId = '0',
  });

  final List<TiebaReportRecord> records;
  final int total;

  /// 服务端返回的 `data.user_id`。
  ///
  /// 值为 `0` 或空通常代表匿名/会话未确认，客户端不应把匿名空列表当成
  /// 已登录用户确实没有举报记录。
  final String userId;

  bool get isSessionConfirmed {
    final String trimmed = userId.trim();
    if (trimmed.isEmpty) return false;
    final int? parsed = int.tryParse(trimmed);
    if (parsed != null) return parsed > 0;
    return trimmed != '0';
  }
}

/// 进度详情页顶部状态图标语义（`state_icon_type`）。
enum TiebaReportProgressIconType {
  /// `1`：受理中。
  processing(1),

  /// `2`：已完成。
  completed(2),

  /// 未知状态图标值。
  unknown(0);

  const TiebaReportProgressIconType(this.code);

  final int code;

  static TiebaReportProgressIconType fromCode(int code) {
    return switch (code) {
      1 => TiebaReportProgressIconType.processing,
      2 => TiebaReportProgressIconType.completed,
      _ => TiebaReportProgressIconType.unknown,
    };
  }
}

/// 进度页常见问题条目。
class TiebaReportFaqItem {
  const TiebaReportFaqItem({
    required this.question,
    required this.answer,
  });

  final String question;
  final String answer;
}

/// 进度页可选说明块（缺省为 `{ "title": "", "list": [] }`）。
class TiebaReportFaq {
  const TiebaReportFaq({
    this.title = '',
    this.list = const <TiebaReportFaqItem>[],
  });

  final String title;
  final List<TiebaReportFaqItem> list;

  bool get isEmpty => list.isEmpty;

  static const TiebaReportFaq empty = TiebaReportFaq();
}

/// 举报进度详情（`/mg/o/complaint/wise/detail`）。
class TiebaReportProgress {
  const TiebaReportProgress({
    required this.stateIconType,
    this.rawStateIconType = 0,
    this.stateTitle = '',
    this.stateDesc = '',
    required this.complaintId,
    required this.objectType,
    this.rawObjectType = 0,
    this.objectTypeText = '',
    this.complaintTime,
    this.complaintReason = '',
    this.complaintedUserName = '',
    this.content = const <TiebaReportRecordSegment>[],
    this.faq = TiebaReportFaq.empty,
  });

  final TiebaReportProgressIconType stateIconType;
  final int rawStateIconType;

  /// 服务端下发的状态标题与说明文案。
  final String stateTitle;
  final String stateDesc;

  final String complaintId;
  final TiebaReportObjectType objectType;
  final int rawObjectType;

  /// 服务端 `obj_type_text`，空时回退 [objectType.label]。
  final String objectTypeText;

  final DateTime? complaintTime;
  final String complaintReason;
  final String complaintedUserName;

  /// 官方进度页仅对主题贴与回复贴展示内容片段。
  final List<TiebaReportRecordSegment> content;

  final TiebaReportFaq faq;

  String get displayObjectTypeText =>
      objectTypeText.trim().isNotEmpty ? objectTypeText.trim() : objectType.label;
}
