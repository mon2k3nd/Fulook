import 'package:material_ui/material_ui.dart';

import 'package:fulook/l10n/app_strings.dart';
import 'package:fulook/theme/fulook_theme.dart';

enum FulookFeedbackTone { info, success, warning, error }

class FulookFeedback {
  FulookFeedback._();

  static String friendlyError(
    Object? error, {
    String? fallback,
  }) {
    final effectiveFallback = fallback ??
        AppStrings.t(
          'Đã xảy ra sự cố, vui lòng thử lại.',
          'Something went wrong, please try again.',
        );
    if (error == null) return effectiveFallback;
    final raw = error.toString().trim();
    if (raw.isEmpty) return effectiveFallback;
    final lower = raw.toLowerCase();

    if (lower.contains('enospc') ||
        lower.contains('no space') ||
        lower.contains('storage full') ||
        lower.contains('disk full')) {
      return AppStrings.t(
        'Bộ nhớ thiết bị đã đầy. Vui lòng giải phóng dung lượng rồi thử lại.',
        'Device storage is full. Please free up space and try again.',
      );
    }
    if (lower.contains('outofmemory') ||
        lower.contains('oom') ||
        lower.contains('out of memory')) {
      return AppStrings.t(
        'Ảnh có dung lượng quá lớn, bộ nhớ tạm không đủ để xử lý.',
        'Image is too large to process with available temporary memory.',
      );
    }
    if (lower.contains('permission') ||
        lower.contains('denied') ||
        lower.contains('eperm') ||
        lower.contains('eacces')) {
      return AppStrings.t(
        'Ứng dụng chưa có đủ quyền truy cập. Vui lòng kiểm tra trong Cài đặt.',
        'Missing required permissions. Please check Settings.',
      );
    }
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('network') ||
        lower.contains('connection refused') ||
        lower.contains('connection reset')) {
      return AppStrings.t(
        'Không có kết nối mạng. Vui lòng kiểm tra Wi-Fi hoặc dữ liệu di động.',
        'No network connection. Please check Wi-Fi or mobile data.',
      );
    }
    if (lower.contains('timeout') || lower.contains('timed out')) {
      return AppStrings.t(
        'Thao tác mất quá nhiều thời gian, vui lòng thử lại.',
        'Operation timed out. Please try again.',
      );
    }
    if (lower.contains('corrupt') ||
        lower.contains('decode') ||
        lower.contains('invalid image') ||
        lower.contains('empty image')) {
      return AppStrings.t(
        'Tệp ảnh bị lỗi hoặc không đúng định dạng.',
        'Image file is corrupted or in an invalid format.',
      );
    }
    if (lower.contains('camera') ||
        lower.contains('bind_err') ||
        lower.contains('no_capture') ||
        lower.contains('video_err')) {
      return AppStrings.t(
        'Máy ảnh đang bận hoặc không phản hồi, vui lòng thử lại.',
        'Camera is busy or unresponsive. Please try again.',
      );
    }
    return effectiveFallback;
  }

  static void show(
    BuildContext context,
    String message, {
    FulookFeedbackTone tone = FulookFeedbackTone.info,
    Duration duration = const Duration(seconds: 3),
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final c = context.fulook;

    final (IconData icon, Color accent) = switch (tone) {
      FulookFeedbackTone.success => (
          Icons.check_circle_rounded,
          const Color(0xFF16A34A),
        ),
      FulookFeedbackTone.warning => (
          Icons.warning_amber_rounded,
          const Color(0xFFD97706),
        ),
      FulookFeedbackTone.error => (
          Icons.error_outline_rounded,
          const Color(0xFFDC2626),
        ),
      FulookFeedbackTone.info => (
          Icons.info_outline_rounded,
          c.skyDeep,
        ),
    };

    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: duration,
        backgroundColor: c.isDark ? const Color(0xFF16202B) : c.bgCard,
        elevation: 6,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: accent.withValues(alpha: c.isDark ? 0.42 : 0.30),
            width: 1.0,
          ),
        ),
        content: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => messenger.hideCurrentSnackBar(),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: c.isDark ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: c.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.32,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static void showSuccess(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) =>
      show(context, message, tone: FulookFeedbackTone.success, duration: duration);

  static void showInfo(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) =>
      show(context, message, tone: FulookFeedbackTone.info, duration: duration);

  static void showWarning(
    BuildContext context,
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) =>
      show(context, message, tone: FulookFeedbackTone.warning, duration: duration);

  static void showError(
    BuildContext context,
    Object? error, {
    String? fallback,
    Duration duration = const Duration(seconds: 3),
  }) =>
      show(
        context,
        error is String ? error : friendlyError(error, fallback: fallback),
        tone: FulookFeedbackTone.error,
        duration: duration,
      );
}
