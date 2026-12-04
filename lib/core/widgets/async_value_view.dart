import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'common_widgets.dart';

/// Renders an [AsyncValue] with consistent loading / error / data handling so
/// screens don't repeat the `when(...)` boilerplate.
class AsyncValueView<T> extends StatelessWidget {
  const AsyncValueView({
    super.key,
    required this.value,
    required this.data,
    this.onRetry,
    this.loading,
    this.keepDataOnRefresh = false,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) data;
  final VoidCallback? onRetry;
  final Widget? loading;

  /// Keeps showing the last data while it is loaded again, so that a list stays
  /// where it was scrolled to. Otherwise [loading] takes its place.
  final bool keepDataOnRefresh;

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: keepDataOnRefresh,
      data: data,
      loading: () =>
          loading ?? const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorRetry(message: '$err', onRetry: onRetry),
    );
  }
}
