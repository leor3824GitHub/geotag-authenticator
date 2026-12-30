import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// A project, drawn the same on the map and in lists. A filled square with a round badge has signed photos;
/// a hollow one has none. A thin, pale one has no usable location.
class ProjectMark extends StatelessWidget {
  const ProjectMark({super.key, required this.hasPhotos, this.hasLocation = true, this.size = 26, this.count});

  final bool hasPhotos;
  final bool hasLocation;
  final double size;

  /// How many projects share this point.
  final int? count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final scheme = Theme.of(context).colorScheme;
    final badge = size * .58;
    return ExcludeSemantics(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: hasPhotos ? colors.record : scheme.surface,
              border: hasLocation
                  ? Border.all(color: colors.record, width: size * .15)
                  : Border.all(color: scheme.outline, width: 1.5),
              boxShadow: [BoxShadow(color: scheme.surface, spreadRadius: 1)],
            ),
            child: count == null
                ? null
                : Text(
                    '$count',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: hasPhotos ? scheme.surface : scheme.onSurface,
                    ),
                  ),
          ),
          if (hasPhotos)
            Positioned(
              top: -badge / 2,
              right: -badge / 2,
              child: Container(
                width: badge,
                height: badge,
                decoration: BoxDecoration(
                  color: colors.photo,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// An icon and a line of text. A caution also gets the caution color.
class IconLine extends StatelessWidget {
  const IconLine(this.icon, this.text, {super.key, this.isCaution = false});

  final IconData icon;
  final String text;
  final bool isCaution;

  @override
  Widget build(BuildContext context) {
    final color = isCaution ? context.colors.caution : null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color ?? Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ],
      ),
    );
  }
}

/// A caution that must not be missed.
class CautionBox extends StatelessWidget {
  const CautionBox(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 4),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    decoration: BoxDecoration(color: context.colors.cautionGround, borderRadius: BorderRadius.circular(8)),
    child: IconLine(Icons.warning_amber_rounded, text, isCaution: true),
  );
}

/// One project in a list, on its own tinted card so that long names do not run together.
class ProjectTile extends StatelessWidget {
  const ProjectTile({
    super.key,
    required this.mark,
    required this.name,
    required this.details,
    required this.onTap,
    this.maxLines,
    this.trailing,
  });

  final Widget mark;
  final String name;
  final String details;
  final VoidCallback onTap;
  final int? maxLines;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(
      color: context.colors.ground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        minLeadingWidth: 22,
        horizontalTitleGap: 10,
        leading: mark,
        title: Text(
          name,
          maxLines: maxLines,
          overflow: maxLines == null ? null : TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        subtitle: details.isEmpty
            ? null
            : Padding(padding: const EdgeInsets.only(top: 2), child: Text(details)),
        trailing: trailing,
        onTap: onTap,
      ),
    ),
  );
}
