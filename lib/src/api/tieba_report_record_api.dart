/// 举报记录与处理进度可选接口。
///
/// 与 [TiebaApi] 分开定义：界面通过 `api is TiebaReportRecordApi` 检测后端是否
/// 支持查询举报记录，避免给 [TiebaApi] 增加抽象成员导致主版本破坏性变更。
library;

import '../model/report_record.dart';

abstract interface class TiebaReportRecordApi {
  /// 分页查询当前账号的举报记录列表（`/mg/o/complaint/wise/view`）。
  ///
  /// [pn] 从 `1` 开始；[rn] 默认与官方 Hybrid 一致为 `20`。
  /// 两个页签（[TiebaReportRecordTab.accepted] / [TiebaReportRecordTab.processing]）
  /// 各自独立分页。
  Future<TiebaReportRecordPage> getReportRecords({
    required TiebaReportRecordTab tab,
    int pn = 1,
    int rn = 20,
  });

  /// 查询单条举报的处理进度与详情（`/mg/o/complaint/wise/detail`）。
  Future<TiebaReportProgress> getReportProgress(String complaintId);
}
