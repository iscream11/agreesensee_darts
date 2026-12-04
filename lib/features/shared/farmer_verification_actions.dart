import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/rsbsa.dart';
import '../../models/enums.dart';
import '../../models/profile.dart';
import '../../providers/app_actions.dart';

/// Verify / reject controls for a farmer's residency (RSBSA) verification,
/// shared by the Technician roster and the MAO/Admin farmer record so both
/// portals change the same field through the same action.
///
/// Verifying requires an RSBSA number and an explicit confirmation that it was
/// checked; the decision is stored with who made it and when.
class FarmerVerificationActions extends ConsumerStatefulWidget {
  const FarmerVerificationActions({
    super.key,
    required this.farmer,
    this.allowReopen = false,
  });

  final Profile farmer;

  /// Also offer "Return to pending" on a verified/rejected farmer (MAO).
  final bool allowReopen;

  @override
  ConsumerState<FarmerVerificationActions> createState() =>
      _FarmerVerificationActionsState();
}

class _FarmerVerificationActionsState
    extends ConsumerState<FarmerVerificationActions> {
  bool _busy = false;

  Future<void> _set(AccountVerification status) async {
    final farmer = widget.farmer;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(switch (status) {
          AccountVerification.verified => 'Verify ${farmer.fullName}?',
          AccountVerification.rejected => 'Reject verification?',
          _ => 'Return to pending?',
        }),
        content: Text(switch (status) {
          AccountVerification.verified =>
            'Confirm that RSBSA ${Rsbsa.displayLabel(farmer.rsbsaNumber!)} belongs to '
                '${farmer.fullName}, checked against the RSBSA registry or '
                'the farmer\'s RSBSA ID. Your name and today\'s date will be '
                'recorded.',
          AccountVerification.rejected =>
            'Mark ${farmer.fullName}\'s RSBSA number as not matching the '
                'registry. Your name and today\'s date will be recorded.',
          _ => 'Clear the current decision so the number can be checked '
              'again.',
        }),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final updated = await ref
          .read(appActionsProvider)
          .setFarmerVerification(farmer, status);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content:
                Text('${updated.fullName}: ${updated.verification.label}.')));
      }
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('$e'), backgroundColor: AppColors.danger));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.farmer;
    final pending = f.verification == AccountVerification.pending ||
        f.verification == AccountVerification.unverified;
    final canVerify = f.rsbsaNumber != null;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (pending) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  backgroundColor: AppColors.success),
              onPressed: _busy || !canVerify
                  ? null
                  : () => _set(AccountVerification.verified),
              icon: const Icon(Icons.verified, size: 16),
              label: const Text('Verify'),
            ),
            if (canVerify)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 36),
                    foregroundColor: AppColors.danger),
                onPressed:
                    _busy ? null : () => _set(AccountVerification.rejected),
                icon: const Icon(Icons.gpp_bad_outlined, size: 16),
                label: const Text('Reject'),
              ),
            if (!canVerify)
              Text(
                  f.provisionalReference == null
                      ? 'No RSBSA number to verify against.'
                      : 'No RSBSA number to verify against. A provisional '
                          'reference cannot be verified.',
                  style: Theme.of(context).textTheme.labelSmall),
          ] else if (widget.allowReopen)
            TextButton.icon(
              onPressed:
                  _busy ? null : () => _set(AccountVerification.pending),
              icon: const Icon(Icons.undo, size: 16),
              label: const Text('Return to pending'),
            ),
        ],
      ),
    );
  }
}
