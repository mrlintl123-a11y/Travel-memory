import 'package:intl/intl.dart';

class AppDateUtils {
  AppDateUtils._();

  /// 格式：yyyy-MM-dd
  static String formatDate(DateTime date) =>
      DateFormat('yyyy-MM-dd').format(date);

  /// 格式：yyyy年MM月dd日
  static String formatDateCN(DateTime date) =>
      DateFormat('yyyy年MM月dd日').format(date);

  /// 格式：MM-dd HH:mm
  static String formatShort(DateTime date) =>
      DateFormat('MM-dd HH:mm').format(date);

  /// 行程区间：MM.dd - MM.dd
  static String formatTripRange(DateTime start, DateTime end) {
    if (start.year == end.year) {
      return '${DateFormat('MM.dd').format(start)} - '
          '${DateFormat('MM.dd').format(end)}';
    }
    return '${formatDate(start)} - ${formatDate(end)}';
  }

  /// 距今
  static String relativeTime(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inDays > 30) return formatDate(date);
    if (diff.inDays >= 1) return '${diff.inDays}天前';
    if (diff.inHours >= 1) return '${diff.inHours}小时前';
    if (diff.inMinutes >= 1) return '${diff.inMinutes}分钟前';
    return '刚刚';
  }
}
