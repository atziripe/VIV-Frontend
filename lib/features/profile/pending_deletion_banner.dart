import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/analytics/analytics.dart';
import '../../core/theme/viv_theme.dart';
import '../../core/utils/dates.dart';
import '../../core/widgets/widgets.dart';
import '../../data/api/viv_api.dart';
import '../../data/providers.dart';

/// Signing back in keeps the account: deleting signs her out, so a pending
/// deletion (`pending_deletion_at` on `/me`) seen while signed in means
/// she's back. It's cancelled once, on its own. Only if that fails does
/// "Your account will be deleted on …  Cancel" stay pinned above [child].
class PendingDeletionBanner extends ConsumerStatefulWidget {
  const PendingDeletionBanner({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<PendingDeletionBanner> createState() => _PendingDeletionBannerState();
}

class _PendingDeletionBannerState extends ConsumerState<PendingDeletionBanner> {
  bool _cancelling = false;
  bool _autoTried = false;

  Future<void> _cancel({bool auto = false}) async {
    setState(() => _cancelling = true);
    try {
      await ref.read(vivApiProvider).cancelAccountDeletion();
      ref.read(analyticsProvider).deletionCancelled();
      ref.invalidate(meProvider);
      await ref.read(meProvider.future);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              auto
                  ? 'Welcome back. Your account won\'t be deleted.'
                  : 'Deletion cancelled. Your account stays.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) showErrorSnack(context, e);
    } finally {
      if (mounted) setState(() => _cancelling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final at = ref.watch(meProvider).value?.pendingDeletionAt;
    if (at == null) return widget.child;
    if (!_autoTried) {
      _autoTried = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _cancel(auto: true);
      });
    }
    final c = context.viv;
    return Column(
      children: [
        Material(
          color: c.tint,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                VivSpace.gutter,
                VivSpace.xs,
                VivSpace.xs,
                VivSpace.xs,
              ),
              child: Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 18, color: c.accent),
                  const SizedBox(width: VivSpace.xs),
                  Expanded(
                    child: Text(
                      'Your account will be deleted on ${Dates.dayMonth(at)}.',
                      style: VivType.caption.copyWith(color: c.ink, fontSize: 13),
                    ),
                  ),
                  _cancelling
                      ? const Padding(
                          padding: EdgeInsets.all(VivSpace.sm),
                          child: SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : TextButton(
                          onPressed: _cancel,
                          child: Text(
                            'Cancel',
                            style: VivType.caption.copyWith(
                              color: c.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          // The banner already took the status-bar inset.
          child: MediaQuery.removePadding(context: context, removeTop: true, child: widget.child),
        ),
      ],
    );
  }
}
