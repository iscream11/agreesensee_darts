import 'package:flutter/material.dart';

/// A compact KPI tile (icon, value, label) used across dashboards.
///
/// With [onTap] the tile opens the records its value is counted from, and
/// says so ("View records").
class MetricTile extends StatelessWidget {
  const MetricTile({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.color,
    this.caption,
    this.onTap,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Color? color;
  final String? caption;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = color ?? theme.colorScheme.primary;
    final radius = BorderRadius.circular(16);
    final tile = Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: radius,
        border: Border.all(color: c.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, color: c, size: 22),
            const SizedBox(height: 8),
          ],
          // Scale the value down rather than overflow when the tile is narrow.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (caption != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                caption!,
                // The grid sizes each row to its tallest tile, so a caption can
                // wrap. Cutting it ("1,066.2 t expected • 5 …") hid the very
                // figure the reader came for.
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: c),
              ),
            ),
          if (onTap != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'View records',
                    style: theme.textTheme.labelSmall?.copyWith(
                        color: c, fontWeight: FontWeight.w800),
                  ),
                  Icon(Icons.chevron_right, size: 14, color: c),
                ],
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return tile;
    return Semantics(
      button: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(borderRadius: radius, onTap: onTap, child: tile),
      ),
    );
  }
}

/// A responsive grid for [MetricTile]s.
///
/// Unlike `GridView.count(childAspectRatio: …)` — which gives every cell a
/// FIXED height and therefore clips/overflows when content (or the system font
/// scale) grows — this lays tiles out in a [Wrap] with a computed width and
/// **intrinsic height**, so a tile can never overflow vertically. Columns
/// reduce automatically on narrow screens so tiles are never cramped.
class MetricGrid extends StatelessWidget {
  const MetricGrid({
    super.key,
    required this.children,
    this.columns = 2,
    this.spacing = 12,
    this.minTileWidth = 150,
  });

  final List<Widget> children;

  /// Desired (maximum) number of columns; reduced to fit [minTileWidth].
  final int columns;
  final double spacing;
  final double minTileWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width;
        var cols = columns;
        while (cols > 1 &&
            (maxW - spacing * (cols - 1)) / cols < minTileWidth) {
          cols--;
        }
        final tileW = (maxW - spacing * (cols - 1)) / cols;
        // A short last row (3 tiles in 2 columns) stretches to the full width
        // instead of leaving an empty slot.
        final lastRow = children.length % cols;
        final lastW = lastRow == 0
            ? tileW
            : (maxW - spacing * (lastRow - 1)) / lastRow;
        final firstOfLastRow = children.length - lastRow;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (var i = 0; i < children.length; i++)
              SizedBox(
                width: (i >= firstOfLastRow ? lastW : tileW) > 0
                    ? (i >= firstOfLastRow ? lastW : tileW)
                    : maxW,
                child: children[i],
              ),
          ],
        );
      },
    );
  }
}

/// A label/value row used in detail panels.
class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.valueColor,
    this.emphasize = false,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Color? valueColor;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: 8),
          ],
          // The value gets the larger share: a short label beside a long value
          // ("farmer@agrisense.ph") used to break the value mid-word.
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
                color: valueColor ?? theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
