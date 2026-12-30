import 'package:material_ui/material_ui.dart';

class SettingsGroup extends StatelessWidget {
  const SettingsGroup(this.title, this.rows, {super.key});

  final String? title;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title != null)
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 8),
          child: Text(
            title!,
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
        ),
      Material(
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (index, row) in rows.indexed) ...[
              if (index > 0)
                const Divider(height: 1, indent: 16, endIndent: 16),
              row,
            ],
          ],
        ),
      ),
      if (title != null) const SizedBox(height: 26),
    ],
  );
}
